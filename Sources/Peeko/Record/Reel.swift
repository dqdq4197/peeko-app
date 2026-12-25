import AVFoundation

/// 남긴 조각 하나. 때는 원본 동영상에서 잰다.
struct Clip: Codable, Equatable, Identifiable {
    static let shortest = 0.1, rates: [Double] = [1, 1.5, 2, 4]
    /// 멈춘 장면은 이만큼의 원본을 아주 천천히 흘린 조각이다. 때를 옮기는 셈이 다른 조각과 같아 줌과 글, 포인터가 그대로 따라온다.
    static let sliver = 1e-4, holds: ClosedRange<Double> = 0.2...600
    var isHold: Bool { rate < 0.01 }
    var id = UUID()
    var start: Double, end: Double, rate = 1.0
    /// 빠르기를 반영한 길이.
    var length: Double { (end - start) / rate }
}

/// 조각을 이어 붙인 동영상. 조각 사이의 빈 곳이 지운 곳이라 언제든 되살릴 수 있다.
///
/// 때를 재는 방법이 둘이다. '원본'은 녹화한 동영상에서의 때, '이은 때'는 지운 곳을 당겨 붙이고 빠르기를 반영한 때다.
/// 앞뒤로 잘라 낸 곳은 흐리게 보여 주므로 이은 때에도 들어 있다.
struct Reel: Equatable {
    let duration: Double
    /// 하나 이상. 때 순서대로 두고 겹치지 않는다.
    private(set) var clips: [Clip] { didSet { chart = Chart(clips, duration) } }
    /// 때를 옮길 때마다 조각을 처음부터 더하지 않게, 조각이 놓인 자리를 한 번만 셈해 둔다.
    private var chart: Chart
    private struct Chart {
        /// at[i]는 i번째 조각이 시작하는 이은 때. 끝에 전체 길이가 하나 더 있다.
        let runs: [Clip], at: [Double]
        init(_ clips: [Clip], _ duration: Double) {
            var r = clips; if !r.isEmpty { r[0].start = 0; r[r.count - 1].end = duration }
            var a = [0.0]; a.reserveCapacity(r.count + 1)
            for c in r { a.append(a[a.count - 1] + c.length) }
            runs = r; at = a
        }
        /// 참이 되는 첫 번호. 앞은 모두 거짓이고 뒤는 모두 참이어야 한다.
        static func first(_ n: Int, _ yes: (Int) -> Bool) -> Int {
            var lo = 0, hi = n
            while lo < hi { let m = (lo + hi) / 2; if yes(m) { hi = m } else { lo = m + 1 } }
            return lo
        }
    }
    static func == (a: Reel, b: Reel) -> Bool { a.duration == b.duration && a.clips == b.clips }

    init(duration: Double) { self.duration = duration; clips = [Clip(start: 0, end: duration)]; chart = Chart(clips, duration) }
    /// 손상된 값이면 자르지 않은 동영상으로 본다.
    init(duration: Double, clips: [Clip]?) {
        self.init(duration: duration)
        guard let c = clips?.sorted(by: { $0.start < $1.start }), !c.isEmpty, c[0].start >= 0, c.last!.end <= duration + 0.01,
              c.allSatisfy({ $0.end > $0.start && ($0.isHold ? $0.rate > 0 && $0.length <= Self.longestHold : (0.25...8).contains($0.rate)) }), zip(c, c.dropFirst()).allSatisfy({ $0.end <= $1.start + 1e-6 }) else { return }
        self.clips = c
        self.clips[c.count - 1].end = min(duration, c.last!.end)
        seal()
        // 만드는 동안에는 didSet이 불리지 않는다.
        chart = Chart(self.clips, duration)
    }
    private static let longestHold = Clip.holds.upperBound + 1
    /// 멈춘 장면이 끝에 오면 눈에 띄지 않을 만큼의 장면을 덧댄다. 앞뒤로 잘라 낸 곳을 되살릴 때 그 장면이 늘어난다.
    private mutating func seal() {
        if clips[0].isHold, clips[0].start > 1e-9 { clips.insert(Clip(start: max(0, clips[0].start - Clip.sliver * 2), end: clips[0].start), at: 0) }
        if let l = clips.last, l.isHold, l.end < duration - 1e-9 { clips.append(Clip(start: l.end, end: min(duration, l.end + Clip.sliver * 2))) }
    }

    /// 앞뒤로 잘라 낸 곳까지 넣은 조각. 재생할 동영상은 이것으로 만들어, 양 끝을 당기는 동안에는 바뀌지 않는다.
    var runs: [Clip] { chart.runs }
    var total: Double { chart.at[chart.at.count - 1] }
    var isWhole: Bool { clips.count == 1 && clips[0].start == 0 && clips[0].end == duration && clips[0].rate == 1 }
    /// 남길 구간을 이은 때로.
    var window: Trim { var t = Trim(duration: total); t.setEnd(joined(clips.last!.end)); t.setStart(joined(clips[0].start)); return t }

    /// 원본의 때를 이은 때로. 지운 곳은 이음매가 된다.
    func joined(_ t: Double) -> Double {
        let i = Chart.first(chart.runs.count) { t <= chart.runs[$0].end }, at = chart.at[i]
        guard i < chart.runs.count, t >= chart.runs[i].start else { return at }
        let r = chart.runs[i]
        return r.rate == 1 && at == r.start ? t : at + (t - r.start) / r.rate
    }
    /// 이은 때를 원본의 때로. 이음매에서는 뒤 조각의 시작, before면 앞 조각의 끝.
    func source(_ u: Double, before: Bool = false) -> Double {
        let n = chart.runs.count - 1, i = Chart.first(n) { before ? u <= chart.at[$0 + 1] : u < chart.at[$0 + 1] - 1e-6 }, at = chart.at[i]
        if i < n { let r = chart.runs[i]; return r.rate == 1 && at == r.start ? max(0, u) : min(r.end, max(r.start, r.start + (u - at) * r.rate)) }
        let last = chart.runs[n]
        return last.rate == 1 && at == last.start ? min(duration, max(last.start, u)) : min(duration, max(last.start, last.start + (u - at) * last.rate))
    }
    func joined(_ z: Zoom) -> Zoom {
        var z = z
        z.start = joined(z.start); z.end = joined(z.end)
        for i in z.stops.indices {
            z.stops[i].t = joined(z.stops[i].t)
            // 옮겨 가는 동안이 거의 다 지워졌으면 정해진 빠르기로 옮긴다.
            if let w = z.stops[i].way { let a = joined(w.lowerBound), b = joined(w.upperBound); z.stops[i].way = b - a >= 0.15 ? a...min(b, a + max(0.15, w.upperBound - w.lowerBound)) : nil }
        }
        return z
    }
    /// 지운 곳에 든 때인지.
    func isCut(_ t: Double) -> Bool { let i = Chart.first(chart.runs.count) { t <= chart.runs[$0].end }; return i == chart.runs.count || t < chart.runs[i].start }
    func index(at t: Double) -> Int? { { i in i < clips.count && t >= clips[i].start ? i : nil }(Chart.first(clips.count) { t < clips[$0].end }) }

    // MARK: 고치기

    func canSplit(_ t: Double) -> Bool { index(at: t).map { t - clips[$0].start >= Clip.shortest && clips[$0].end - t >= Clip.shortest } ?? false }
    mutating func split(_ t: Double) {
        guard canSplit(t), let i = index(at: t) else { return }
        var right = clips[i]
        right.id = UUID(); right.start = t; clips[i].end = t
        clips.insert(right, at: i + 1)
    }
    mutating func remove(_ id: UUID) {
        guard clips.count > 1, let i = clips.firstIndex(where: { $0.id == id }) else { return }
        let c = clips.remove(at: i)
        // 멈춤을 빼도 그 장면은 남는다.
        if c.isHold {
            if i > 0, !clips[i - 1].isHold, abs(clips[i - 1].end - c.start) < 1e-6 { clips[i - 1].end = c.end; join(i - 1) }
            else if i < clips.count, !clips[i].isHold, abs(clips[i].start - c.end) < 1e-6 { clips[i].start = c.start }
        }
        seal()
    }
    /// 장면을 멈춰 둔다. 이미 멈춘 곳이면 그만큼 늘린다.
    @discardableResult mutating func hold(at t: Double, _ seconds: Double) -> UUID? {
        if let c = clips.first(where: { $0.isHold && t >= $0.start - 1e-9 && t <= $0.end + 1e-9 }) { setHold(c.id, c.length + seconds); return c.id }
        guard let i = clips.firstIndex(where: { t >= $0.start - 1e-9 && t <= $0.end + 1e-9 }) else { return nil }
        let c = clips[i], s = max(c.start, min(t, c.end - Clip.sliver)), e = min(c.end, s + Clip.sliver), made = Clip(start: s, end: e, rate: (e - s) / max(1e-3, seconds))
        var parts = [made]
        if s - c.start > 1e-6 { var l = c; l.end = s; parts.insert(l, at: 0) }
        if c.end - e > 1e-6 { var r = c; r.start = e; if parts.count > 1 { r.id = UUID() }; parts.append(r) }
        clips.replaceSubrange(i...i, with: parts)
        seal()
        return made.id
    }
    mutating func setHold(_ id: UUID, _ seconds: Double) { if let i = clips.firstIndex(where: { $0.id == id }), clips[i].isHold { clips[i].rate = (clips[i].end - clips[i].start) / min(Clip.holds.upperBound, max(1e-3, seconds)) } }
    /// i번째 조각 뒤에 지운 길이.
    func cut(after i: Int) -> Double { i + 1 < clips.count ? clips[i + 1].start - clips[i].end : 0 }
    mutating func restore(after i: Int) { if cut(after: i) > 0 { clips.insert(Clip(start: clips[i].end, end: clips[i + 1].start), at: i + 1) } }
    /// 나누기만 하고 지우지 않은 이음매를 다시 붙인다.
    func canJoin(_ i: Int) -> Bool { i >= 0 && i + 1 < clips.count && cut(after: i) < 1e-6 && clips[i].rate == clips[i + 1].rate }
    mutating func join(_ i: Int) { if canJoin(i) { clips[i].end = clips[i + 1].end; clips.remove(at: i + 1) } }
    mutating func setRate(_ id: UUID, _ r: Double) { if let i = clips.firstIndex(where: { $0.id == id }), !clips[i].isHold { clips[i].rate = r } }
    /// 첫 조각이나 끝 조각이 너무 짧아지지 않는 데까지만 당긴다.
    mutating func setStart(_ t: Double) { let c = clips[0]; clips[0].start = max(0, min(t, c.end - min(0.2, 0.2 * c.rate, c.end - c.start, duration))) }
    mutating func setEnd(_ t: Double) { let i = clips.count - 1; clips[i].end = min(duration, max(t, clips[i].start + min(0.2, 0.2 * clips[i].rate, clips[i].end - clips[i].start, duration))) }
    /// 이 때의 앞이나 뒤를 통째로 버린다.
    mutating func dropBefore(_ t: Double) { while clips.count > 1, clips[0].end <= t + (clips[0].isHold ? 1e-9 : 0.01) { clips.removeFirst() }; setStart(t); seal() }
    mutating func dropAfter(_ t: Double) { while clips.count > 1, clips.last!.start >= t - (clips.last!.isHold ? 1e-9 : 0.01) { clips.removeLast() }; setEnd(t); seal() }

    // MARK: 동영상

    /// 재생하고 내보낼 때 쓸 이은 동영상의 짜임새. 나누기만 한 곳은 하나로 본다. 비었으면 원본 그대로다.
    var plan: [Clip] {
        var out: [Clip] = []
        for r in runs {
            if let l = out.last, l.rate == r.rate, r.start - l.end < 1e-6 { out[out.count - 1].end = r.end } else { out.append(r) }
        }
        return out.count == 1 && out[0].rate == 1 ? [] : out
    }
    static func compose(_ tracks: [AVAssetTrack], _ plan: [Clip]) throws -> AVMutableComposition {
        let film = AVMutableComposition()
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }
        let made = try tracks.map { t -> (AVAssetTrack, AVMutableCompositionTrack) in
            guard let c = film.addMutableTrack(withMediaType: t.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError("동영상을 이을 수 없습니다.") }
            c.preferredTransform = t.preferredTransform
            return (t, c)
        }
        var at = CMTime.zero
        for p in plan {
            let range = CMTimeRange(start: time(p.start), end: time(p.end))
            for (from, to) in made {
                if p.isHold {
                    // 멈춘 동안에는 녹화한 소리가 없다. 화면이 소리보다 먼저 끝났으면 마지막 장면을 쓴다.
                    guard from.mediaType == .video else { continue }
                    let last = CMTimeMaximum(from.timeRange.start, CMTimeMinimum(range.start, from.timeRange.end - range.duration))
                    try to.insertTimeRange(CMTimeRange(start: last, duration: range.duration), of: from, at: at)
                    continue
                }
                // 소리가 화면보다 짧을 수 있다. 있는 만큼만 넣는다.
                let have = range.intersection(from.timeRange)
                if have.duration > .zero { try to.insertTimeRange(have, of: from, at: at + (have.start - range.start)) }
            }
            var length = range.duration
            if p.rate != 1 { length = time(p.length); film.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: length) }
            at = at + length
        }
        return film
    }
    /// 다른 스레드에서 쓸 수 있게 파일에서 새로 읽어 만든다. screen을 주면 화면은 거기에서, 소리는 본 영상에서 가져온다.
    static func asset(_ url: URL, _ plan: [Clip], screen: URL? = nil, music: Backing? = nil) async throws -> AVAsset {
        let asset = AVURLAsset(url: url)
        guard !plan.isEmpty || screen != nil || music != nil else { return asset }
        let film = screen.map { AVURLAsset(url: $0) } ?? asset
        var tracks = Array(try await film.loadTracks(withMediaType: .video).prefix(1))
        tracks += try await asset.loadTracks(withMediaType: .audio)
        for t in tracks { _ = try await t.load(.timeRange, .preferredTransform) }
        let made = try compose(tracks, plan.isEmpty ? [Clip(start: 0, end: try await asset.load(.duration).seconds)] : plan)
        if let music {
            var open: [String: (AVURLAsset, AVAssetTrack)] = [:]
            for f in Set((music.music.map { [$0.file] } ?? []) + (music.rows.joined() + music.voice).map(\.file)) { open[f] = try await Song.track(try Effect.url(f)) }
            try withExtendedLifetime(open) { try lay(music, { open[$0]?.1 }, into: made) }
        }
        return made
    }
}
