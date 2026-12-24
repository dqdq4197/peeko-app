import AVFoundation
import SwiftUI

/// 동영상에 든 소리마다의 크기. Peeko는 컴퓨터 소리와 마이크를 따로 녹음하므로 하나씩 조절할 수 있다.
enum Loudness {
    static let range: ClosedRange<Double> = 0...2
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
            for t in rest { let p = AVMutableAudioMixInputParameters(track: t); p.setVolume(Float(music.level), at: .zero); mix.inputParameters.append(p) }
        }
        return mix
    }
}

extension MovieModel {
    /// 소리마다의 이름. 컴퓨터 소리(두 채널)와 마이크(한 채널)가 함께 있을 때만 구분할 수 있다.
    static func names(_ channels: [Int]) -> [String] {
        channels == [2, 1] ? ["컴퓨터 소리", "마이크"] : channels.count == 1 ? ["소리"] : channels.indices.map { "소리 \($0 + 1)" }
    }
    /// 소리를 모두 껐는지. 다시 켜면 끄기 전의 크기로 돌아온다.
    var muted: Bool {
        get { audible && levels.allSatisfy { $0 == 0 } && (tune?.level ?? 0) == 0 && (effects.isEmpty || effectLevel == 0) }
        set { if newValue != muted { edit { levels = newValue ? levels.map { _ in 0 } : loud; tune?.level = newValue ? 0 : loudTune; if !effects.isEmpty { effectLevel = newValue ? 0 : loudEffect } } } }
    }
    /// 들릴 소리가 하나라도 있는지.
    var audible: Bool { hasSound || tune != nil || !effects.isEmpty }
    func silenceMusic() { setMusicLevel(tune?.level == 0 ? loudTune : 0) }
    func setLevel(_ i: Int, _ v: Double) {
        guard progress == nil, levels.indices.contains(i) else { return }
        let v = min(Loudness.range.upperBound, max(0, v))
        guard v != levels[i] else { return }
        if before != nil { levels[i] = v } else { edit { levels[i] = v } }
    }
    func silence(_ i: Int) { setLevel(i, levels[i] == 0 ? loud[i] : 0) }
}

/// 소리 단추와 그 아래의 크기 막대.
struct SoundButton: View {
    @ObservedObject var model: MovieModel
    @LocalState private var open = false
    var body: some View {
        let on = model.levels.contains { $0 != 1 } || model.tune != nil || !model.effects.isEmpty, top = max(model.levels.max() ?? 0, model.tune?.level ?? 0, model.effects.isEmpty ? 0 : model.effectLevel)
        Button { open.toggle() } label: {
            Image(systemName: Self.symbol(top)).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.accentColor : .primary.opacity(0.8))
                .contentTransition(.symbolEffect(.replace)).frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.09 : 0, tint: .primary))
        .popup($open, .bottom, model.popup) { SoundPanel(model: model) }
        .disabled(model.progress != nil)
        .background {
            if model.audible, model.progress == nil { Button("") { model.muted.toggle() }.keyboardShortcut("m", modifiers: []).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true) }
        }
        .help(model.audible ? "소리, 음악, 효과음 (M으로 끄고 켜기)" : "음악과 효과음 넣기").accessibilityLabel("소리와 음악").accessibilityValue(!model.audible ? "소리 없음" : model.muted ? "꺼짐" : "켜짐")
    }
    static func symbol(_ v: Double) -> String { v == 0 ? "speaker.slash.fill" : v < 0.5 ? "speaker.wave.1" : v <= 1 ? "speaker.wave.2" : "speaker.wave.3" }
}

struct SoundPanel: View {
    @ObservedObject var model: MovieModel
    /// 효과음을 고르는 쪽이 열렸는지.
    @LocalState var picking = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack(alignment: .top) {
            if picking { ChimePicker(model: model) { picking = false }.transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }
            else { levels.transition(still ? .opacity : .move(edge: .leading).combined(with: .opacity)) }
        }
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: picking).font(.system(size: 12.5)).padding(10).frame(width: 290).clipped()
    }
    private var levels: some View {
        VStack(spacing: 6) {
            ForEach(model.levels.indices, id: \.self) { i in
                let v = model.levels[i], name = model.sounds[i]
                HStack(spacing: 6) {
                    Button { model.silence(i) } label: {
                        Image(systemName: name == "마이크" ? (v == 0 ? "mic.slash.fill" : "mic.fill") : SoundButton.symbol(v)).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(v == 0 ? Color.secondary : .primary.opacity(0.8)).contentTransition(.symbolEffect(.replace)).frame(width: 34, height: 34).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(v == 0 ? "\(name) 켜기" : "\(name) 끄기").accessibilityLabel(v == 0 ? "\(name) 켜기" : "\(name) 끄기")
                    FillSlider(name: name, value: Binding(get: { CGFloat(model.levels[i]) }, set: { model.setLevel(i, Double($0)) }), range: 0...2, normal: 1,
                               text: { "\(Int(($0 * 100).rounded()))%" }, held: { $0 ? model.beginEdit() : model.endEdit() })
                }
            }
            if !model.levels.isEmpty { Divider().padding(.vertical, 2) }
            MusicRow(model: model)
            EffectRow(model: model) { picking = true }
        }
    }
}
