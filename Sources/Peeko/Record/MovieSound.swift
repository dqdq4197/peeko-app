import AVFoundation
import SwiftUI

/// 동영상에 든 소리마다의 크기. Peeko는 컴퓨터 소리와 마이크를 따로 녹음하므로 하나씩 조절할 수 있다.
enum Loudness {
    static let range: ClosedRange<Double> = 0...2
    static func symbol(_ v: Double) -> String { v == 0 ? "speaker.slash.fill" : v < 0.5 ? "speaker.wave.1" : v <= 1 ? "speaker.wave.2" : "speaker.wave.3" }
    /// 파일에서 읽은 값이 소리의 수와 맞지 않거나 벗어나면 녹음한 그대로 본다.
    static func checked(_ v: [Double]?, count: Int) -> [Double] {
        guard let v, v.count == count, v.allSatisfy({ $0.isFinite && range.contains($0) }) else { return Array(repeating: 1, count: count) }
        return v
    }
    /// 모두 녹음한 그대로면 nil. 섞는 과정을 거치지 않는다.
    /// 얹은 소리는 늘 뒤에 있다. 음악이 먼저, 효과음 줄이 그다음이다.
    static func mix(_ tracks: [AVAssetTrack], _ levels: [Double], music: Backing? = nil) -> AVAudioMix? {
        let own = Array(tracks.dropLast(music?.count ?? 0)), levels = levels.isEmpty ? own.map { _ in 1 } : levels
        guard levels.count == own.count, music != nil || levels.contains(where: { $0 != 1 }) else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = zip(own, levels).map { t, v in
            let p = AVMutableAudioMixInputParameters(track: t)
            p.setVolume(Float(v), at: .zero)
            return p
        }
        if let music {
            var rest = tracks.suffix(music.count)
            if let m = music.music, let t = rest.popFirst() { let p = AVMutableAudioMixInputParameters(track: t); m.score.apply(p, level: m.level); mix.inputParameters.append(p) }
            let talk = music.voice.isEmpty ? nil : rest.popLast()
            for (t, row) in zip(rest, music.rows) {
                let p = AVMutableAudioMixInputParameters(track: t)
                p.setVolume(Float(music.level), at: .zero)
                if row.contains(where: { $0.shape != .init() || $0.skip > 0 }) { for s in row { shape(s, music.level, p) } }
                mix.inputParameters.append(p)
            }
            if let talk {
                // 잘린 곳에서 톡 튀지 않게 아주 짧게 키우고 줄인다. 같은 녹음이 이어지는 곳은 그대로 둔다.
                let p = AVMutableAudioMixInputParameters(track: talk), v = Float(music.voiceLevel), soft = 0.008
                func ramp(_ a: Float, _ b: Float, _ from: Double, _ to: Double) { let s = CMTime(seconds: from, preferredTimescale: 48_000), e = CMTime(seconds: to, preferredTimescale: 48_000); if e > s { p.setVolumeRamp(fromStartVolume: a, toEndVolume: b, timeRange: CMTimeRange(start: s, end: e)) } }
                func runs(_ a: Backing.Shot, _ b: Backing.Shot) -> Bool { a.file == b.file && abs(a.at + a.length - b.at) < 1e-3 && abs(a.skip + a.length - b.skip) < 1e-3 }
                let all = music.voice
                for (i, s) in all.enumerated() {
                    let a = i > 0 && runs(all[i - 1], s), b = i + 1 < all.count && runs(s, all[i + 1])
                    if !a { ramp(0, v, s.at, s.at + soft) }
                    ramp(v, v, s.at + (a ? 0 : soft), s.at + s.length - (b ? 0 : soft))
                    if !b { ramp(v, 0, s.at + s.length - soft, s.at + s.length) }
                }
                mix.inputParameters.append(p)
            }
        }
        return mix
    }
}

extension Loudness {
    /// 효과음 하나의 크기와 서서히. 앞이 잘린 소리는 톡 튀지 않게 아주 짧게 키운다.
    fileprivate static func shape(_ s: Backing.Shot, _ level: Double, _ p: AVMutableAudioMixInputParameters) {
        let all = s.skip + s.length, r = s.shape.ramps(all), v = s.shape.level * level
        func at(_ t: Double) -> Float { Float(s.shape.gain(t, all) * level) }
        func ramp(_ a: Double, _ b: Double, _ from: Float, _ to: Float) {
            let x = CMTime(seconds: s.at + a - s.skip, preferredTimescale: 48_000), y = CMTime(seconds: s.at + b - s.skip, preferredTimescale: 48_000)
            if y > x { p.setVolumeRamp(fromStartVolume: from, toEndVolume: to, timeRange: CMTimeRange(start: x, end: y)) }
        }
        var t = s.skip
        if r.rise > t { ramp(t, r.rise, at(t), Float(v)); t = r.rise } else if s.skip > 0 { let e = min(all, t + 0.004); ramp(t, e, 0, at(e)); t = e }
        let end = max(t, all - r.fall)
        ramp(t, end, Float(v), Float(v)); ramp(end, all, at(end), r.fall > 0 ? 0 : Float(v))
    }
}

extension MovieModel {
    /// 소리마다의 이름. 컴퓨터 소리(두 채널)와 마이크(한 채널)가 함께 있을 때만 구분할 수 있다.
    static func names(_ channels: [Int]) -> [String] {
        channels == [2, 1] ? [L("컴퓨터 소리"), L("마이크")] : channels.count == 1 ? [L("소리")] : channels.indices.map { L("소리 \($0 + 1)") }
    }
    /// 소리를 모두 껐는지. 다시 켜면 끄기 전의 크기로 돌아온다.
    var muted: Bool {
        get { audible && levels.allSatisfy { $0 == 0 } && (tune?.level ?? 0) == 0 && (effects.isEmpty || effectLevel == 0) && (says.isEmpty || sayLevel == 0) }
        set { if newValue != muted { edit { levels = newValue ? levels.map { _ in 0 } : loud; tune?.level = newValue ? 0 : loudTune; if !effects.isEmpty { effectLevel = newValue ? 0 : loudEffect }; if !says.isEmpty { sayLevel = newValue ? 0 : loudSay } } } }
    }
    /// 들릴 소리가 하나라도 있는지.
    var audible: Bool { hasSound || tune != nil || !effects.isEmpty || !says.isEmpty }
    var loudest: Double { max(levels.max() ?? 0, tune?.level ?? 0, effects.isEmpty ? 0 : effectLevel, says.isEmpty ? 0 : sayLevel) }
    func silenceMusic() { setMusicLevel(tune?.level == 0 ? loudTune : 0) }
    func setLevel(_ i: Int, _ v: Double) {
        guard progress == nil, levels.indices.contains(i) else { return }
        let v = min(Loudness.range.upperBound, max(0, v))
        guard v != levels[i] else { return }
        if before != nil { levels[i] = v } else { edit { levels[i] = v } }
    }
    func silence(_ i: Int) { setLevel(i, levels[i] == 0 ? loud[i] : 0) }
}

