import AVFoundation
import SwiftUI

/// 영상에 놓은 효과음. 장면에 맞춰 놓는 소리라 원본의 때로 적는다. 앞을 자르거나 빨리 감아도 그 장면을 따라간다.
struct Effect: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Peeko에 든 소리의 이름이나, 보관함에 넣은 파일의 이름.
    var file: String, name: String
    /// 소리가 가장 세게 울리는 순간이 놓이는 때. 그 순간을 모르는 소리는 시작하는 때다.
    var at: Double
    /// 이 소리만의 크기와 높낮이, 서서히 커지고 작아지는 시간. 그대로면 적지 않는다.
    var level: Double?, pitch: Double?, rise: Double?, fall: Double?
    static let pitches: ClosedRange<Double> = -12...12, longest = 1.0

    /// 높낮이를 바꾸면 테이프처럼 빠르기도 함께 바뀐다.
    var rate: Double { pow(2, (pitch ?? 0) / 12) }
    /// 실제로 들려줄 소리의 이름.
    var source: String { Pitched.file(file, pitch ?? 0) }
    /// 시작하고 나서 가장 세게 울리기까지.
    var lead: Double { (Sfx.of(file)?.hit ?? 0) / rate }
    var shape: Shape { .init(level: level ?? 1, rise: rise ?? 0, fall: fall ?? 0) }
    /// 놓인 자리와 상관없이 바로 바뀌어 들리는 것.
    struct Shape: Sendable, Equatable { var level = 1.0, rise = 0.0, fall = 0.0 }

    /// 화면에 보일 이름. Peeko에 든 소리는 적어 둔 이름 대신 앱이 지금 보여 주는 말로 부른다.
    var title: String { Self.name(file) ?? name }
    func checked(_ duration: Double) -> Effect? {
        guard Self.owns(file) || MusicStore.valid(file), at.isFinite, at >= 0, at <= duration + 0.01 else { return nil }
        func kept(_ v: Double?, _ r: ClosedRange<Double>) -> Double? { v.flatMap { $0.isFinite && r.contains($0) ? $0 : nil } }
        var e = self
        e.level = kept(level, Loudness.range); e.pitch = kept(pitch, Self.pitches); e.rise = kept(rise, 0...Self.longest); e.fall = kept(fall, 0...Self.longest)
        return e
    }
    /// 앱에 든 소리인지. 예전에 들어 있던 소리(Chime)도 그 소리로 만든 영상을 위해 남겨 둔다.
    static func owns(_ file: String) -> Bool { Sfx.of(file) != nil || Chime.of(file) != nil }
    static func name(_ file: String) -> String? { Sfx.of(file)?.name ?? Chime.of(file)?.name }
    static func file(_ url: URL) -> String? { Sfx.of(url)?.file ?? Chime.of(url)?.file }
    static func url(_ file: String) throws -> URL {
        if let p = Pitched.split(file) { return try Pitched.url(p.file, p.pitch) }
        return try Sfx.of(file)?.url ?? Chime.of(file)?.url() ?? MusicStore.url(file)
    }
}

/// 미리 듣기, 저장, 미리 보기가 함께 쓰는 얹은 소리. 때는 모두 이은 때다.
struct Backing: Sendable, Equatable {
    struct Music: Sendable, Equatable { var file: String, score: Score, level: Double }
    struct Shot: Sendable, Equatable { var file: String, at: Double, length: Double, skip = 0.0, id: UUID? = nil, shape = Effect.Shape() }
    var music: Music?
    /// 한 줄에는 겹치지 않는 소리만 있다. 줄마다 소리 트랙 하나가 된다.
    var rows: [[Shot]] = []
    var level = 1.0
    /// 입힌 목소리. 서로 겹치지 않는다.
    var voice: [Shot] = [], voiceLevel = 1.0
    var isEmpty: Bool { music == nil && rows.isEmpty && voice.isEmpty }
    var count: Int { (music == nil ? 0 : 1) + rows.count + (voice.isEmpty ? 0 : 1) }

    /// 겹치는 소리는 다른 줄로 보낸다. 형식이 다른 파일은 한 줄에 섞지 않는다.
    static func rows(_ shots: [Shot]) -> [[Shot]] {
        var out: [[Shot]] = []
        func kind(_ f: String) -> String { Pitched.split(f) != nil ? Pitched.mark : Sfx.of(f) != nil ? Sfx.mark : Chime.of(f) != nil ? Chime.mark : f }
        for s in shots.sorted(by: { ($0.at, $0.file) < ($1.at, $1.file) }) {
            if let i = out.firstIndex(where: { $0.last!.at + $0.last!.length <= s.at + 1e-6 && kind($0.last!.file) == kind(s.file) }) { out[i].append(s) } else { out.append([s]) }
        }
        return out
    }
    /// 소리가 놓인 모양이 같은지. 크기만 바뀌면 동영상을 다시 잇지 않아도 된다.
    func fits(_ o: Backing) -> Bool { bare == o.bare && voice == o.voice && music?.file == o.music?.file && music?.score.at == o.music?.score.at && music?.score.length == o.music?.score.length }
}

extension Reel {
    static func lay(_ b: Backing, _ track: (String) -> AVAssetTrack?, into film: AVMutableComposition) throws {
        if let m = b.music { guard let t = track(m.file) else { throw CaptureError(L("음악을 넣을 수 없습니다.")) }; try lay(t, m.score, into: film) }
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }
        for row in b.rows + (b.voice.isEmpty ? [] : [b.voice]) {
            guard let c = film.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError(L("효과음을 넣을 수 없습니다.")) }
            for s in row {
                guard let t = track(s.file) else { throw CaptureError(L("효과음을 넣을 수 없습니다.")) }
                try c.insertTimeRange(CMTimeRange(start: t.timeRange.start + time(s.skip), duration: CMTimeMinimum(t.timeRange.duration - time(s.skip), time(s.length))), of: t, at: time(s.at))
            }
        }
    }
}

private extension Backing {
    var bare: [[Shot]] { rows.map { $0.map { var s = $0; s.shape = .init(); return s } } }
}

/// 고른 소리를 바로 들려준다.
@MainActor
enum Listen {
    private static var player: AVAudioPlayer?
    /// 점검할 때는 소리를 내지 않는다.
    static var silent = false
    private(set) static var last: String?
    static func note(_ file: String) { last = file }
    static func play(_ file: String, _ level: Double = 1) { play(Effect(file: file, name: "", at: 0), level) }
    /// 이 소리만의 크기와 높낮이까지 더해서 들려준다.
    static func play(_ e: Effect, _ level: Double = 1) {
        last = e.file
        guard !silent, let u = try? Effect.url(e.source), let p = e.shape == .init() ? try? AVAudioPlayer(contentsOf: u) : bake(u, e.shape).flatMap({ try? AVAudioPlayer(data: $0) }) else { return }
        player?.stop(); player = p; p.volume = Float(min(1, max(0, level))); p.play()
    }
    /// 크기와 서서히를 입힌 소리 파일.
    static func bake(_ url: URL, _ s: Effect.Shape) -> Data? {
        guard let b = try? Pitched.read(url), let c = b.floatChannelData else { return nil }
        let n = Int(b.frameLength), ch = Int(b.format.channelCount), rate = b.format.sampleRate, all = Double(n) / rate
        var d = Data(capacity: 44 + n * ch * 2)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * ch * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(ch)); put(UInt32(rate)); put(UInt32(rate) * UInt32(ch * 2)); put(UInt16(ch * 2)); put(UInt16(16)); d.append(contentsOf: Array("data".utf8)); put(UInt32(n * ch * 2))
        for i in 0..<n { let g = s.gain(Double(i) / rate, all); for k in 0..<ch { put(Int16(max(-1, min(1, Double(c[k][i]) * g)) * 32767)) } }
        return d
    }
}

/// 높낮이를 바꾼 소리. 영상에서 구간의 빠르기를 바꾸면 그 구간을 중간부터 읽을 때 macOS가 멈추므로,
/// 바꾼 소리를 여느 소리 파일로 만들어 두고 미리 듣기와 저장, 들어 보기가 모두 그 파일을 쓴다.
enum Pitched {
    static let mark = "pitch"
    static var folder: URL { Chime.folder.deletingLastPathComponent().appendingPathComponent("pitch-1", isDirectory: true) }
    /// 높낮이까지 적은 이름. 예: pitch+5_tone-pop-medium-out
    static func file(_ file: String, _ pitch: Double) -> String { pitch == 0 ? file : "\(mark)\(pitch > 0 ? "+" : "")\(pitch)_\(file)" }
    static func split(_ name: String) -> (file: String, pitch: Double)? {
        guard name.hasPrefix(mark), let i = name.firstIndex(of: "_"), let p = Double(name[name.index(name.startIndex, offsetBy: mark.count)..<i]), p.isFinite, Effect.pitches.contains(p) else { return nil }
        return (String(name[name.index(after: i)...]), p)
    }
    static func url(_ file: String, _ pitch: Double) throws -> URL {
        let to = folder.appendingPathComponent(Self.file(file, pitch) + ".wav"), fm = FileManager.default
        if fm.fileExists(atPath: to.path) { return to }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? fm.removeItem(at: part) }
        try write(try read(Effect.url(file)), pow(2, pitch / 12), part)
        do { try fm.moveItem(at: part, to: to) } catch { if !fm.fileExists(atPath: to.path) { throw error } }
        return to
    }
    static func read(_ url: URL) throws -> AVAudioPCMBuffer {
        let f = try AVAudioFile(forReading: url)
        guard f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw CaptureError(L("소리를 넣을 수 없습니다")) }
        try f.read(into: b); return b
    }
    /// 테이프처럼 빠르기와 높낮이를 함께 바꿔 48kHz로 적는다.
    private static func write(_ b: AVAudioPCMBuffer, _ rate: Double, _ to: URL) throws {
        let ch = min(2, b.format.channelCount), bad = CaptureError(L("소리를 넣을 수 없습니다"))
        guard let fast = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: (b.format.sampleRate * rate).rounded(), channels: ch, interleaved: false),
              let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let a = AVAudioPCMBuffer(pcmFormat: fast, frameCapacity: b.frameLength), let from = b.floatChannelData, let into = a.floatChannelData,
              let c = AVAudioConverter(from: fast, to: out), let r = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 48_000 / fast.sampleRate) + 4096) else { throw bad }
        a.frameLength = b.frameLength
        for k in 0..<Int(ch) { into[k].update(from: from[k], count: Int(b.frameLength)) }
        if ch == 1 { c.channelMap = [0, 0] }
        c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        var fed = false, failed: NSError?
        let end = c.convert(to: r, error: &failed) { _, s in if fed { s.pointee = .endOfStream; return nil }; fed = true; s.pointee = .haveData; return a }
        guard end != .error, r.frameLength > 0 else { throw failed ?? bad }
        let f = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
        try f.write(from: r)
    }
}

extension Effect.Shape {
    /// 소리가 짧으면 커지고 작아지는 시간을 길이에 맞춰 줄인다.
    func ramps(_ length: Double) -> (rise: Double, fall: Double) { let k = min(1, length / max(1e-6, rise + fall)); return (rise * k, fall * k) }
    func gain(_ t: Double, _ length: Double) -> Double {
        let r = ramps(length)
        return level * (r.rise > 0 ? min(1, max(0, t / r.rise)) : 1) * (r.fall > 0 ? min(1, max(0, (length - t) / r.fall)) : 1)
    }
}

extension MovieModel {
    enum Mark { case zoom, clip, tune, effect, span, note, sign, say, caption }
    /// 한 번에 하나만 고른다.
    func alone(_ m: Mark) {
        switch m { case .zoom: unfold(.zoom); case .tune: unfold(.music); case .effect: unfold(.effect); case .span: unfold(.face); case .say: unfold(.say); case .caption: unfold(.caption); case .note: unfold(.note); case .sign: unfold(.sign); case .clip: break }
        if m != .zoom, picked != nil { picked = nil }
        if m != .clip, pickedClip != nil { pickedClip = nil }
        if m != .tune, pickedTune != nil { pickedTune = nil }
        if m != .effect, pickedEffect != nil { pickedEffect = nil }
        if m != .span, pickedSpan != nil { pickedSpan = nil }
        if m != .say, pickedSay != nil { pickedSay = nil }
        if m != .caption, pickedCaption != nil { pickedCaption = nil }
        if m != .sign, pickedSign != nil { pickedSign = nil }
        if m != .note, pickedNote != nil { pickedNote = nil }
    }
    /// 이은 때에서 효과음이 울리는 자리. hit는 가장 세게 울리는 때다. 잘라 낸 장면의 것은 없다.
    func place(_ e: Effect) -> (at: Double, length: Double, hit: Double)? {
        guard let s = songs[e.file], !reel.isCut(e.at) else { return nil }
        let hit = reel.joined(e.at), at = max(0, hit - e.lead)
        return (at, s.seconds / e.rate - (at - (hit - e.lead)), hit)
    }
    var shots: [Backing.Shot] { shots(effects) }
    /// 들어 보는 소리까지 더한 것. 바꿀 소리를 고르는 중이면 그 자리의 것 대신 들린다.
    var rehearsal: Backing? { sample.map { s in Backing(music: backing?.music, rows: Backing.rows(shots(effects.filter { $0.id != swapping } + [s])), voice: voiceShots) } }
    private func shots(_ all: [Effect]) -> [Backing.Shot] {
        let t = trim
        return all.compactMap { e in
            guard let p = place(e), p.hit >= t.start - 1e-6, p.hit < t.end - 0.01 else { return nil }
            // 앞을 자른 곳에 걸치면 남은 뒤쪽만 들린다.
            let from = max(p.at, t.start), skip = from - (p.hit - e.lead)
            return .init(file: e.source, at: from, length: min(p.length - (from - p.at), t.end - from), skip: max(0, skip), id: e.id, shape: e.shape)
        }
    }
    var backing: Backing? {
        let b = Backing(music: tune.flatMap { t in score.map { .init(file: t.file, score: $0, level: t.level) } }, rows: Backing.rows(shots), level: effectLevel, voice: voiceShots, voiceLevel: sayLevel)
        return b.isEmpty ? nil : b
    }

    /// u는 이은 때. 없으면 재생선 자리에 넣는다.
    func addEffect(_ c: Chime, at u: Double? = nil) { insert(name: c.name, at: u) { let u = try c.url(); return (c.file, try await Song.load(u)) } }
    func addEffect(_ t: Sfx, at u: Double? = nil) { RecentTones.use(t.id); insert(name: t.name, at: u, lead: t.hit) { (t.file, try await Song.load(t.url)) } }
    func addEffect(_ url: URL, at u: Double? = nil) {
        if let t = Sfx.of(url) { addEffect(t, at: u); return }
        if let c = Chime.of(url) { addEffect(c, at: u); return }
        guard MusicStore.canAdd(url) else { HUD.show(L("소리 파일만 넣을 수 있습니다")); incoming = nil; return }
        let keep = keeps
        insert(name: Self.title(url), at: u) { let f = try MusicStore.add(url, keep: keep); return (f, try await Song.load(MusicStore.url(f))) }
    }
    private func insert(name: String, at u: Double?, lead: Double = 0, _ read: @escaping @Sendable () async throws -> (String, Song)) {
        guard progress == nil else { return }
        endSample()
        // 바꿀 소리를 고르는 중이면 자리와 설정은 두고 소리만 바꾼다.
        if let id = swapping, u == nil { swap(id, name, read); return }
        // 읽는 동안 재생선이 움직여도 누른 때의 자리에 넣는다.
        let spot = inside(max(u ?? reel.joined(time), trim.start + lead)), at = u == nil && spot == reel.joined(time) ? time : reel.source(spot)
        Task {
            do {
                let (file, s) = try await Task.detached(operation: read).value
                guard !closed, progress == nil else { return }
                endEdit(); songs[file] = s
                let e = Effect(file: file, name: name, at: at)
                edit { effects.append(e) }
                incoming = nil; pickedEffect = e.id
                Listen.play(file, effectLevel)
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            } catch { incoming = nil; HUD.show((error as? CaptureError)?.localizedDescription ?? L("소리를 넣을 수 없습니다")) }
        }
    }
    /// 저장될 구간 안으로.
    private func inside(_ u: Double) -> Double { let t = trim; return min(max(t.start, t.end - min(0.1, t.length)), max(t.start, u)) }
    func removeEffect(_ id: UUID) { guard progress == nil, effects.contains(where: { $0.id == id }) else { return }; pickedEffect = nil; edit { effects.removeAll { $0.id == id } } }
    func removeEffects() { guard progress == nil, !effects.isEmpty else { return }; pickedEffect = nil; edit { effects = [] } }
    /// 바로 뒤에 하나 더 놓는다.
    func copyEffect(_ e: Effect) {
        guard progress == nil, let p = place(e) else { return }
        var c = e; c.id = UUID(); c.at = reel.source(inside(p.hit + max(0.2, p.length)))
        edit { effects.append(c) }; pickedEffect = c.id
    }
    func moveEffect(_ id: UUID, to u: Double) { if progress == nil, let i = effects.firstIndex(where: { $0.id == id }) { effects[i].at = reel.source(inside(u)) } }
    func setEffectLevel(_ v: Double) {
        let v = min(Loudness.range.upperBound, max(0, v))
        guard progress == nil, v != effectLevel else { return }
        if before != nil { effectLevel = v } else { edit { effectLevel = v } }
    }
    private func swap(_ id: UUID, _ name: String, _ read: @escaping @Sendable () async throws -> (String, Song)) {
        Task {
            do {
                let (file, s) = try await Task.detached(operation: read).value
                guard !closed, progress == nil else { return }
                endEdit(); songs[file] = s
                edit { if let i = effects.firstIndex(where: { $0.id == id }) { effects[i].file = file; effects[i].name = name } }
                pickedEffect = id; swapping = nil; choosing = false
                if let e = effects.first(where: { $0.id == id }) { Listen.play(e, effectLevel) }
            } catch { HUD.show((error as? CaptureError)?.localizedDescription ?? L("소리를 넣을 수 없습니다")) }
        }
    }
    /// 고른 효과음만 바꾼다. 막대를 끄는 동안에는 한 번의 일로 묶인다.
    func changeEffect(_ id: UUID, _ run: (inout Effect) -> Void) {
        guard progress == nil, let i = effects.firstIndex(where: { $0.id == id }) else { return }
        var e = effects[i]; run(&e)
        if e.level == 1 { e.level = nil }; if e.pitch == 0 { e.pitch = nil }; if e.rise == 0 { e.rise = nil }; if e.fall == 0 { e.fall = nil }
        guard e != effects[i] else { return }
        if before != nil { effects[i] = e } else { edit { effects[i] = e } }
    }

    /// 클릭과 줌, 글과 표시가 나오는 때에 어울리는 소리. 이미 소리가 놓인 때는 건너뛴다.
    var fitting: [Effect] {
        var want: [(String, Double)] = clicks.map { ("click-mouse-medium", $0.t) }
        if zoomOn { for z in zooms { let a = z.approach; want.append(("move-zoom-in", (a.lowerBound + a.upperBound) / 2)); want.append(("move-zoom-out", z.end - z.fall / 2)) } }
        want += notes.map { ($0.style == .title ? "whoosh-medium-medium" : "pop-medium-out", $0.start) } + signs.map { ("pop-small-out", $0.start) }
        var out: [Effect] = []
        let t = trim, last = max(t.start, t.end - 0.05)
        for (id, at) in want.sorted(by: { $0.1 < $1.1 }) {
            guard let tone = Sfx.of(Sfx.mark + id), at.isFinite, at >= 0, at <= duration, !reel.isCut(at) else { continue }
            let u = reel.joined(at)
            // 같은 소리가 겹쳐 울리지 않게 하고, 직접 놓은 소리도 건드리지 않는다.
            guard u >= t.start, u <= last, !effects.contains(where: { abs($0.at - at) < 0.12 }), !out.contains(where: { $0.file == tone.file && abs($0.at - at) < 0.12 }) else { continue }
            out.append(Effect(file: tone.file, name: tone.name, at: at))
        }
        return out
    }
    func fitEffects() {
        guard progress == nil, take == nil else { return }
        let all = fitting
        guard !all.isEmpty else { HUD.show(effects.isEmpty ? L("소리를 맞출 클릭이나 줌, 글이 없습니다") : L("맞출 곳에 이미 소리가 있습니다")); return }
        Task {
            do {
                for f in Set(all.map(\.file)) where songs[f] == nil { let u = try Effect.url(f); let s = try await Task.detached { try await Song.load(u) }.value; songs[f] = s }
                guard !closed, progress == nil else { return }
                // 읽는 동안 놓인 소리나 바뀐 장면까지 보고 넣는다.
                endEdit(); let all = fitting.filter { songs[$0.file] != nil }
                guard !all.isEmpty else { return }
                edit { effects += all }; layer = .effect; choosing = false
                HUD.show(L("어울리는 소리 \(all.count)개를 넣었습니다"))
            } catch { HUD.show(L("소리를 넣을 수 없습니다")) }
        }
    }
    func silenceEffects() { setEffectLevel(effectLevel == 0 ? loudEffect : 0) }

    /// 넣은 파일을 배경 음악과 효과음 사이에서 바꾼다.
    func useAsMusic(_ e: Effect) {
        guard progress == nil, let s = songs[e.file] else { return }
        let t = Tune(file: e.file, name: e.name, level: s.fit(over: hasSound))
        edit { effects.removeAll { $0.id == e.id }; tune = t }; pickedTune = t.id
    }
    func useAsEffect(_ t: Tune) {
        guard progress == nil, let p = score?.at else { return }
        let e = Effect(file: t.file, name: t.name, at: reel.source(inside(p)))
        edit { tune = nil; effects.append(e) }; pickedEffect = e.id
    }
    func chooseEffect() {
        guard progress == nil else { return }
        popup.close(); stopPlaying()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]; p.message = L("효과음으로 쓸 소리를 고르세요"); p.prompt = L("넣기")
        if p.runModal() == .OK, let u = p.url { addEffect(u) }
    }
}
