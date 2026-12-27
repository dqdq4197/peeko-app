import AVFoundation
import Speech

/// 받아 적은 낱말. 때는 소리 파일에서 잰다.
struct Heard: Equatable, Sendable {
    var text: String, start: Double, end: Double, sure = 1.0
    /// 비슷하게 들린 다른 말.
    var others: [String] = []
    /// 앞말과 띄어 쓰지 않는다. 일본어와 중국어에 쓴다.
    var tight = false
    var ends: Bool { text.last.map { ".?!。？！".contains($0) } == true }
}

/// 읽어 둔 긴 소리. 몇 시간짜리면 1GB에 가까우므로 메모리에 쌓지 않고 임시 파일에 두고 필요한 곳만 읽는다. 파일은 이름을 지워 두어, 앱이 갑자기 끝나도 남지 않는다.
final class LongSound: RandomAccessCollection, @unchecked Sendable {
    private let file: UnsafeMutablePointer<FILE>
    private var base: UnsafeMutableRawPointer?
    private(set) var count = 0
    var startIndex: Int { 0 }
    var endIndex: Int { count }
    subscript(i: Int) -> Int16 { base!.load(fromByteOffset: i * 2, as: Int16.self) }
    init() throws {
        guard let f = tmpfile() else { throw CaptureError("소리를 읽을 자리를 만들지 못했습니다.") }
        file = f
    }
    deinit { if let base { munmap(base, count * 2) }; fclose(file) }
    func add(_ d: [Int16]) throws {
        guard fwrite(d, 2, d.count, file) == d.count else { throw CaptureError("저장 공간이 모자라 소리를 읽지 못했습니다.") }
        count += d.count
    }
    /// 다 적은 뒤에 읽을 수 있게 연다.
    func seal() throws {
        guard fflush(file) == 0 else { throw CaptureError("저장 공간이 모자라 소리를 읽지 못했습니다.") }
        guard count > 0 else { return }
        guard let p = mmap(nil, count * 2, PROT_READ, MAP_PRIVATE, fileno(file), 0), p != MAP_FAILED else { count = 0; throw CaptureError("소리를 읽을 수 없습니다.") }
        base = p
    }
}

/// 말 한 토막을 글로 옮기는 것. 소리는 언제나 이 Mac 안에서만 다룬다.
protocol Scribe: Sendable { func write(_ s: [Int16]) async throws -> [Heard] }

enum Dictation {
    static let rate = 16_000
    /// 고를 수 있는 말. 이름은 그 말로 적는다.
    static let tongues: [(id: String, name: String)] = [("ko-KR", "한국어"), ("en-US", "English"), ("ja-JP", "日本語"), ("zh-CN", "中文"), ("es-ES", "Español"), ("fr-FR", "Français"), ("de-DE", "Deutsch")]
    static var usual: String { let l = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "ko"; return tongues.first { $0.id.hasPrefix(l) }?.id ?? "ko-KR" }
    static func tight(_ id: String) -> Bool { id.hasPrefix("ja") || id.hasPrefix("zh") }

    /// 받아쓰기를 준비한다. 처음 쓰는 말이면 macOS가 자료를 내려받고, 그동안 waiting을 부른다.
    static func open(_ id: String, waiting: @escaping @Sendable () -> Void) async throws -> any Scribe {
        if #available(macOS 26, *), SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) {
            let have = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == l.identifier(.bcp47) }, t = NewScribe.maker(l)
            if !have, await AssetInventory.status(forModules: [t]) != .installed {
                waiting()
                if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await r.downloadAndInstall() }
            }
            return NewScribe(locale: l, tight: tight(id))
        }
        return try await OldScribe.open(id)
    }

    /// 이어 붙인 영상에서 소리를 읽을 곳. 파일의 때 start부터 length만큼이 원본의 때 at에 놓인다.
    struct Bit: Equatable, Sendable { var url: URL, track: Int, start: Double, length: Double, at: Double }
    /// 소리 하나를 읽는다. 늦게 시작하는 소리는 앞을 비워 영상의 때와 맞춘다.
    static func read(_ url: URL, _ index: Int) async throws -> LongSound { try await read([Bit(url: url, track: index, start: 0, length: .infinity, at: 0)]) }
    static func read(_ bits: [Bit]) async throws -> LongSound {
        let out = try LongSound(); var have = 0
        func blank(to n: Int) throws { while have < n { let k = min(n - have, rate * 10); try out.add([Int16](repeating: 0, count: k)); have += k } }
        for b in bits {
            let asset = AVURLAsset(url: b.url), all = try await asset.loadTracks(withMediaType: .audio)
            guard all.indices.contains(b.track) else { throw CaptureError("소리를 읽을 수 없습니다.") }
            let t = all[b.track], range = try await t.load(.timeRange), r = try AVAssetReader(asset: asset)
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                                        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            guard r.canAdd(o) else { throw CaptureError("소리를 읽을 수 없습니다.") }
            r.add(o)
            var from = max(b.start, range.start.seconds), end = Int.max
            if b.length.isFinite {
                guard from < min(b.start + b.length, range.end.seconds) else { continue }
                r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), duration: CMTime(seconds: b.start + b.length - from, preferredTimescale: 48_000))
                end = Int((b.at + b.length) * Double(rate))
            } else { from = max(0, range.start.seconds) }
            guard r.startReading() else { throw CaptureError("소리를 읽을 수 없습니다.") }
            try blank(to: Int((b.at + from - b.start) * Double(rate)))
            while let s = await o.next() {
                if Task.isCancelled { r.cancelReading(); throw CancellationError() }
                guard let b = s.dataBuffer else { continue }
                var d = [Int16](repeating: 0, count: b.dataLength / 2)
                CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 2, destination: &d)
                if d.count > end - have { d.removeLast(d.count - max(0, end - have)) }
                if !d.isEmpty { try out.add(d); have += d.count }
            }
            guard r.status == .completed else { throw CaptureError("소리를 읽을 수 없습니다.") }
        }
        try out.seal(); return out
    }

    /// 말을 쉬는 곳에서 나눈 토막. 긴 소리를 통째로 주면 받아쓰기가 숫자와 뒷말을 자주 놓친다.
    static func parts<S: RandomAccessCollection>(_ s: S) -> [Range<Int>] where S.Element == Int16, S.Index == Int {
        let box = rate / 20, n = s.count / box
        guard n > 3 else { return [] }
        let db = (0..<n).map { i -> Double in var e = 0.0; for j in (i * box)..<((i + 1) * box) { let v = Double(s[j]) / 32768; e += v * v }; return 10 * log10(e / Double(box) + 1e-10) }
        let sorted = db.sorted(), top = sorted[n * 95 / 100], line = max(-55, min(sorted[n / 20] + 9, top - 18))
        guard top > -50 else { return [] }
        var spans: [(a: Int, b: Int)] = []
        for i in 0..<n where db[i] > line { if let l = spans.last, i - l.b <= 7 { spans[spans.count - 1].b = i + 1 } else { spans.append((i, i + 1)) } }
        spans.removeAll { $0.b - $0.a < 3 }
        // 쉬지 않고 오래 말하면 그 안에서 가장 조용한 곳을 찾아 나눈다.
        var cut: [(a: Int, b: Int)] = []
        for var p in spans {
            while p.b - p.a > 400 { let m = ((p.a + 160)..<(p.a + 400)).min { db[$0] < db[$1] }!; cut.append((p.a, m)); p.a = m }
            cut.append(p)
        }
        return cut.indices.map { i in
            let before = i > 0 ? (cut[i].a - cut[i - 1].b) / 2 : cut[i].a, after = i + 1 < cut.count ? (cut[i + 1].a - cut[i].b) / 2 : n - cut[i].b
            return (cut[i].a - min(6, before)) * box..<(cut[i].b + min(6, after)) * box
        }
    }
    /// 토막마다 받아 적으며 알린다. 끝난 만큼을 0~1로 함께 준다.
    static func run<S: RandomAccessCollection & Sendable>(_ s: S, _ scribe: any Scribe, each: @escaping @Sendable ([Heard], Double) async -> Void) async throws -> [Heard] where S.Element == Int16, S.Index == Int {
        var out: [Heard] = []
        for p in parts(s) {
            try Task.checkCancellation()
            let at = Double(p.lowerBound) / Double(rate), end = Double(p.upperBound) / Double(rate)
            let new = try await scribe.write(Array(s[p])).map { h in var h = h; h.start = min(end, at + max(0, h.start)); h.end = min(end, max(h.start + 0.02, at + h.end)); return h }
            out += new; await each(new, Double(p.upperBound) / Double(s.count))
        }
        return out
    }

    /// 받아쓰기가 준 토막을 낱말로 묶는다. 띄어 쓰지 않은 것은 앞말에 붙인다.
    static func words(_ runs: [(text: String, start: Double, end: Double, sure: Double)], tight: Bool) -> [Heard] {
        var out: [Heard] = []
        for r in runs {
            let t = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if t.allSatisfy({ $0.isPunctuation }) {
                // 소리는 났는데 부호만 적었으면 말을 놓친 것이다. 앞말을 살펴보게 한다.
                guard let l = out.last else { continue }
                if r.text.first?.isWhitespace == true { out[out.count - 1].sure = min(l.sure, r.sure, 0.3) } else if l.text.last?.isPunctuation != true { out[out.count - 1].text += t }
                out[out.count - 1].end = max(l.end, r.end); continue
            }
            if !tight, let l = out.last, r.text.first?.isWhitespace != true { out[out.count - 1].text += t; out[out.count - 1].end = r.end; out[out.count - 1].sure = min(l.sure, r.sure); continue }
            let own = tight ? [t] : t.split(whereSeparator: \.isWhitespace).map(String.init), size = Double(own.reduce(0) { $0 + $1.count })
            var at = r.start
            for w in own { let e = at + (r.end - r.start) * Double(w.count) / size; out.append(Heard(text: w, start: at, end: e, sure: r.sure, tight: tight)); at = e }
        }
        return out
    }
    /// 다른 후보와 한 낱말만 다르면 그 낱말의 다른 말로 적어 둔다.
    static func compare(_ all: [Heard], _ others: [String]) -> [Heard] {
        var all = all; let mine = all.map(\.text)
        for o in others {
            let his = o.split(whereSeparator: \.isWhitespace).map(String.init)
            var a = 0, b = 0
            while a < min(mine.count, his.count), mine[a] == his[a] { a += 1 }
            while b < min(mine.count, his.count) - a, mine[mine.count - 1 - b] == his[his.count - 1 - b] { b += 1 }
            guard mine.count - a - b == 1, (1...2).contains(his.count - a - b) else { continue }
            let w = his[a..<(his.count - b)].joined(separator: " "), bare = { (s: String) in s.trimmingCharacters(in: .punctuationCharacters) }
            if bare(w) != bare(mine[a]), !bare(w).isEmpty, !all[a].others.contains(where: { bare($0) == bare(w) }), all[a].others.count < 3 { all[a].others.append(w) }
        }
        return all
    }
    static func buffer(_ s: [Int16]) -> AVAudioPCMBuffer {
        let f = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(max(1, s.count)))!
        b.frameLength = AVAudioFrameCount(s.count)
        s.withUnsafeBufferPointer { if let p = $0.baseAddress { b.int16ChannelData![0].update(from: p, count: s.count) } }
        return b
    }
}

/// macOS 26부터 있는 받아쓰기. 따로 허락받지 않아도 된다.
@available(macOS 26, *)
struct NewScribe: Scribe {
    let locale: Locale, tight: Bool
    static func maker(_ l: Locale) -> SpeechTranscriber { SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.alternativeTranscriptions], attributeOptions: [.audioTimeRange, .transcriptionConfidence]) }
    func write(_ s: [Int16]) async throws -> [Heard] {
        let t = Self.maker(locale), a = SpeechAnalyzer(modules: [t]), tight = tight
        let got = Task { () -> [Heard] in
            var out: [Heard] = []
            for try await r in t.results where r.isFinal {
                let runs = r.text.runs.map { run -> (text: String, start: Double, end: Double, sure: Double) in
                    let g = run.audioTimeRange, last = out.last?.end ?? 0
                    return (String(r.text[run.range].characters), g?.start.seconds ?? last, g?.end.seconds ?? last, run.transcriptionConfidence ?? 1)
                }
                out += Dictation.compare(Dictation.words(runs, tight: tight), tight ? [] : r.alternatives.map { String($0.characters) })
            }
            return out
        }
        do {
            let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream()
            feed.yield(AnalyzerInput(buffer: Dictation.buffer(s))); feed.finish()
            if let end = try await a.analyzeSequence(inputs) { try await a.finalizeAndFinish(through: end) } else { await a.cancelAndFinishNow() }
            return try await got.value
        } catch { got.cancel(); await a.cancelAndFinishNow(); throw error }
    }
}

/// 그 전의 macOS에서 쓰는 받아쓰기. 기기 밖으로 보내야 하는 말은 받지 않는다.
struct OldScribe: Scribe {
    let id: String
    static func open(_ id: String) async throws -> OldScribe {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.supportsOnDeviceRecognition else { throw CaptureError("이 Mac에는 고른 말의 받아쓰기 자료가 없습니다. 시스템 설정 > 키보드 > 받아쓰기에서 그 언어를 추가해 주세요.") }
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0 == .authorized) } }
        guard ok else { throw CaptureError("받아쓰기가 허용되지 않았습니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 Peeko를 켜 주세요.") }
        return OldScribe(id: id)
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var next: CheckedContinuation<[Heard], Error>?; var task: SFSpeechRecognitionTask?
        init(_ c: CheckedContinuation<[Heard], Error>) { next = c }
        func end(_ r: Result<[Heard], Error>) { lock.lock(); let c = next; next = nil; lock.unlock(); c?.resume(with: r) }
    }
    func write(_ s: [Int16]) async throws -> [Heard] {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: id)) else { return [] }
        r.queue = OperationQueue()
        let q = SFSpeechAudioBufferRecognitionRequest(), tight = Dictation.tight(id)
        q.requiresOnDeviceRecognition = true; q.shouldReportPartialResults = false; q.addsPunctuation = true
        q.append(Dictation.buffer(s)); q.endAudio()
        return try await withCheckedThrowingContinuation { c in
            let once = Once(c)
            once.task = r.recognitionTask(with: q) { got, error in
                if let got, got.isFinal {
                    let all = got.bestTranscription.segments.map { Heard(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration, sure: $0.confidence > 0 ? Double($0.confidence) : 1, others: Array($0.alternativeSubstrings.prefix(3)), tight: tight) }
                    once.end(.success(all.filter { !$0.text.isEmpty }))
                } else if let e = error as NSError? {
                    // 1110은 말소리가 없다는 뜻이다.
                    once.end(e.code == 1110 ? .success([]) : .failure(e))
                }
                _ = r
            }
        }
    }
}
