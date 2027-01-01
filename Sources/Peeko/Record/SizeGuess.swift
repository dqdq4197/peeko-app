import AVFoundation

/// 저장하면 얼마나 될지 미리 어림한다.
///
/// 길이와 화질만으로는 알 수 없다. 화면이 거의 멈춰 있는 녹화는 움직이는 것의 몇 분의 일이다. 그래서 고르게 고른 열두 곳을 실제로 만들어 본다.
/// 압축기는 처음 몇 초를 아껴 쓰므로 한 곳씩 따로 만들면 크게 모자라게 나온다. 저장할 때와 똑같이 하나의 파일로 이어 만든다.
struct SizeGuess: Equatable {
    enum Kind: Hashable { case movie(MovieExport.Quality, Int), gif(Int) }
    /// 1초에 드는 양. 앞뒤를 자르는 동안에는 길이만 곱해 바로 따라가고, 손을 멈추면 다시 잰다.
    var rates: [Kind: Double] = [:]
    /// 무엇을 보고 쟀는지. 그 뒤로 고치지 않았으면 다시 재지 않는다.
    var seen: [Kind: MovieNote.Work] = [:]

    static let count = 12, frames = 14, run = 7
    /// 재 볼 곳. 짧은 동영상은 통째로 만들어 보는 것이 빠르고 정확하다.
    static func spots(_ t: Trim) -> [Trim] {
        guard t.length > Double(count) * 1.25 else { return [t] }
        return (0..<count).map { k in
            var s = Trim(duration: t.duration); let at = t.start + t.length * (Double(k) + 0.5) / Double(count) - 0.5
            s.setEnd(at + 1); s.setStart(at)
            return s
        }
    }
    /// 어림한 값이므로 앞의 두 자리만 보여 준다.
    static func about(_ bytes: Double) -> String {
        guard bytes > 0, bytes.isFinite else { return "" }
        let k = pow(10, floor(log10(bytes)) - 1)
        return L("약 \(DiskRoom.text(Int64((bytes / k).rounded() * k)))")
    }
}

extension MovieModel {
    /// 편집을 멈추고 다른 일도 하지 않을 때만 잰다.
    struct SizeKey: Equatable { let work: MovieNote.Work, free: Bool, wanted: [SizeGuess.Kind] }
    var sizeKey: SizeKey { SizeKey(work: now, free: progress == nil && !playing && take == nil, wanted: wanted) }
    /// 지금 보여 줄 크기들. 원본 화질이 가장 오래 걸리므로 고르지 않았으면 맨 끝에 잰다.
    private var wanted: [SizeGuess.Kind] {
        func film(_ q: MovieExport.Quality) -> SizeGuess.Kind { .movie(q, rate(q)) }
        let rest = weighing ? gifRates.filter { $0 != gifRate }.map(SizeGuess.Kind.gif) : [], own = [film(quality)] + [.small, .tiny].filter { $0 != quality }.map(film), gif = [SizeGuess.Kind.gif(gifRate)]
        return (weighing ? gif + rest + own : own + gif) + (quality == .original ? [] : [film(.original)])
    }

    /// 저장할 크기. 고친 것이 없으면 원본을 그대로 쓰므로 정확히 안다. 만들 수 없는 크기면 없다.
    /// 자르고 나눈 것은 길이로 바로 따라가고, 그 밖의 것을 고쳤으면 다시 잴 때까지 옛 숫자를 보여 주지 않는다.
    func size(_ k: SizeGuess.Kind) -> String? {
        if case .movie(let q, let r) = k, !changed(q, r) { return DiskRoom.text(Int64(bytes)) }
        guard var was = guess.seen[k] else { return L("재는 중") }
        var work = now; was.clips = nil; work.clips = nil
        guard was == work else { return L("재는 중") }
        return guess.rates[k].map { SizeGuess.about($0 * trim.length) }
    }

    /// 지금 고른 화질부터 차례로 잰다. 다시 고치거나 재생하면 그만두고, 이미 잰 것은 남긴다.
    func measure() async {
        let key = sizeKey
        guard key.free, !closed else { return }
        do {
            for k in key.wanted {
                if case .movie(let q, let r) = k, !changed(q, r) { continue }
                guard guess.seen[k] != key.work else { continue }
                do {
                    let n = try await sample(k)
                    try Task.checkCancellation()
                    guess.rates[k] = n; guess.seen[k] = key.work
                } catch {
                    try Task.checkCancellation()
                    // 만들 수 없는 크기면 숫자를 보여 주지 않는다. 까닭은 저장할 때 알린다.
                    guess.rates[k] = nil; guess.seen[k] = key.work
                }
            }
        } catch {}
    }

    /// 재는 동안 쓰는 파일의 이름. 뒤에 누가 만들었는지(프로세스 번호)를 붙인다.
    nonisolated static let scrap = "peeko-size-"
    /// 재던 중에 앱이 꺼지면 파일이 남는다. 처음 잴 때 한 번, 주인이 사라진 것만 치운다.
    private static let swept: Void = sweepScraps()
    nonisolated static func sweepScraps() {
        let folder = FileManager.default.temporaryDirectory
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where n.hasPrefix(scrap) {
            guard let owner = n.dropFirst(scrap.count).split(separator: "-").first.flatMap({ pid_t($0) }), owner > 0, kill(owner, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(n))
        }
    }

    /// 몇 곳만 만들어 1초에 드는 양을 잰다.
    private func sample(_ k: SizeGuess.Kind) async throws -> Double {
        _ = Self.swept
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.scrap)\(getpid())-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        if let n = DiskRoom.free(at: temp.deletingLastPathComponent()), DiskRoom.level(n) == .full { throw CaptureError(L("저장 공간이 모자랍니다.")) }
        func bytes(_ job: @escaping @Sendable () async throws -> Void) async throws -> Double {
            let task = Task.detached(priority: .utility) { try await job() }
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard let n = try URL(fileURLWithPath: temp.path).resourceValues(forKeys: [.fileSizeKey]).fileSize, n > 0 else { throw CaptureError(L("크기를 재지 못했습니다.")) }
            return Double(n)
        }
        try await glided()
        switch k {
        case .movie(let q, let r):
            let spots = SizeGuess.spots(trim), run = recipe(q, rate: r, spots: spots)
            return try await bytes { try await run(temp) { _ in } } / spots.reduce(0) { $0 + $1.length }
        case .gif(let fps):
            // GIF에는 앞 장면과 달라진 곳만 담긴다. 띄엄띄엄 고른 장면만 만든 것과 그 뒤를 조금씩 이어 만든 것을 견주면, 이어지는 한 장에 드는 양을 안다.
            let all = GIF.count(trim.length, fps: Double(fps)), n = SizeGuess.frames, run = SizeGuess.run
            guard all > n * (run + 1) * 3 / 2 else { let make = gifRecipe(fps); return try await bytes { try await make(temp) } / trim.length }
            let heads = (0..<n).map { all * (2 * $0 + 1) / (2 * n) - run / 2 }
            let alone = gifRecipe(fps, only: heads), along = gifRecipe(fps, only: heads.flatMap { Array($0...($0 + run)) })
            let a = try await bytes { try await alone(temp) }, b = try await bytes { try await along(temp) }
            return (a / Double(n) + max(0, b - a) / Double(n * run) * Double(all - 1)) / trim.length
        }
    }
}
