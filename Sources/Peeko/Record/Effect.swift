import AVFoundation
import SwiftUI

/// 영상에 놓은 효과음. 장면에 맞춰 놓는 소리라 원본의 때로 적는다. 앞을 자르거나 빨리 감아도 그 장면을 따라간다.
struct Effect: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Peeko에 든 소리의 이름이나, 보관함에 넣은 파일의 이름.
    var file: String, name: String
    var at: Double
    /// 화면에 보일 이름. Peeko에 든 소리는 적어 둔 이름 대신 앱이 지금 보여 주는 말로 부른다.
    var title: String { Chime.of(file)?.name ?? name }
    func checked(_ duration: Double) -> Effect? { (Chime.of(file) != nil || MusicStore.valid(file)) && at.isFinite && at >= 0 && at <= duration + 0.01 ? self : nil }
    static func url(_ file: String) throws -> URL { try Chime.of(file)?.url() ?? MusicStore.url(file) }
}

/// 미리 듣기, 저장, 미리 보기가 함께 쓰는 얹은 소리. 때는 모두 이은 때다.
struct Backing: Sendable, Equatable {
    struct Music: Sendable, Equatable { var file: String, score: Score, level: Double }
    struct Shot: Sendable, Equatable { var file: String, at: Double, length: Double, skip = 0.0 }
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
        func kind(_ f: String) -> String { Chime.of(f) != nil ? Chime.mark : f }
        for s in shots.sorted(by: { ($0.at, $0.file) < ($1.at, $1.file) }) {
            if let i = out.firstIndex(where: { $0.last!.at + $0.last!.length <= s.at + 1e-6 && kind($0.last!.file) == kind(s.file) }) { out[i].append(s) } else { out.append([s]) }
        }
        return out
    }
    /// 소리가 놓인 모양이 같은지. 크기만 바뀌면 동영상을 다시 잇지 않아도 된다.
    func fits(_ o: Backing) -> Bool { rows == o.rows && voice == o.voice && music?.file == o.music?.file && music?.score.at == o.music?.score.at && music?.score.length == o.music?.score.length }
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

/// 고른 소리를 바로 들려준다.
@MainActor
enum Listen {
    private static var player: AVAudioPlayer?
    /// 점검할 때는 소리를 내지 않는다.
    static var silent = false
    private(set) static var last: String?
    static func play(_ file: String, _ level: Double = 1) {
        last = file
        guard !silent, let u = try? Effect.url(file), let p = try? AVAudioPlayer(contentsOf: u) else { return }
        player?.stop(); player = p; p.volume = Float(min(1, max(0, level))); p.play()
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
    /// 이은 때에서 효과음이 울리는 자리. 잘라 낸 장면의 것은 없다.
    func place(_ e: Effect) -> (at: Double, length: Double)? {
        guard let s = songs[e.file], !reel.isCut(e.at) else { return nil }
        return (reel.joined(e.at), s.seconds)
    }
    var shots: [Backing.Shot] {
        let t = trim
        return effects.compactMap { e in
            guard let p = place(e), p.at >= t.start - 1e-6, p.at < t.end - 0.01 else { return nil }
            return .init(file: e.file, at: p.at, length: min(p.length, t.end - p.at))
        }
    }
    var backing: Backing? {
        let b = Backing(music: tune.flatMap { t in score.map { .init(file: t.file, score: $0, level: t.level) } }, rows: Backing.rows(shots), level: effectLevel, voice: voiceShots, voiceLevel: sayLevel)
        return b.isEmpty ? nil : b
    }

    /// u는 이은 때. 없으면 재생선 자리에 넣는다.
    func addEffect(_ c: Chime, at u: Double? = nil) { insert(name: c.name, at: u) { let u = try c.url(); return (c.file, try await Song.load(u)) } }
    func addEffect(_ url: URL, at u: Double? = nil) {
        if let c = Chime.of(url) { addEffect(c, at: u); return }
        guard MusicStore.canAdd(url) else { HUD.show(L("소리 파일만 넣을 수 있습니다")); incoming = nil; return }
        let keep = keeps
        insert(name: Self.title(url), at: u) { let f = try MusicStore.add(url, keep: keep); return (f, try await Song.load(MusicStore.url(f))) }
    }
    private func insert(name: String, at u: Double?, _ read: @escaping @Sendable () async throws -> (String, Song)) {
        guard progress == nil else { return }
        // 읽는 동안 재생선이 움직여도 누른 때의 자리에 넣는다.
        let spot = inside(u ?? reel.joined(time)), at = u == nil && spot == reel.joined(time) ? time : reel.source(spot)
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
        let c = Effect(file: e.file, name: e.name, at: reel.source(inside(p.at + max(0.2, p.length))))
        edit { effects.append(c) }; pickedEffect = c.id
    }
    func moveEffect(_ id: UUID, to u: Double) { if progress == nil, let i = effects.firstIndex(where: { $0.id == id }) { effects[i].at = reel.source(inside(u)) } }
    func setEffectLevel(_ v: Double) {
        let v = min(Loudness.range.upperBound, max(0, v))
        guard progress == nil, v != effectLevel else { return }
        if before != nil { effectLevel = v } else { edit { effectLevel = v } }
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
