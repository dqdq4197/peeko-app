import AVFoundation
import SwiftUI

/// 소리 패널. 소리마다 크기 막대 한 줄만 두고, 나머지 설정은 그 줄을 펼쳐야 나온다. 한 번에 하나만 펼친다.
extension MovieModel {
    enum Layer { case voice, music, effect }
    /// 시간 줄에서 고른 소리의 줄.
    var pickedLayer: Layer? { pickedSay != nil ? .voice : pickedTune != nil ? .music : pickedEffect != nil ? .effect : nil }
    /// 울리는 차례대로 늘어놓은 효과음. 잘라 낸 장면의 것은 없다.
    var rung: [(effect: Effect, at: Double)] { effects.compactMap { e in place(e).map { (e, $0.at) } }.sorted { $0.1 < $1.1 } }
}

struct SoundSide: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    var body: some View {
        SidePanel(title: L("소리"), key: "A", tabs: model.choosing ? AnyView(back) : nil, close: close, needs: needs, page: model.choosing ? model.shelf ?? "picker" : "") {
            if model.choosing { PanelChip(name: L("내 파일…"), hint: L("내 소리 파일을 효과음으로 넣기")) { model.chooseEffect() }.transition(.opacity) }
        } content: { SoundPanel(model: model) }
    }
    private var back: some View {
        Button { if model.shelf != nil { model.shelf = nil } else { model.choosing = false } } label: {
            HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary); Text(model.shelf.map { $0 == TonePicker.star ? L("즐겨찾기") : $0 } ?? (model.swapping == nil ? L("효과음") : L("다른 소리로 바꾸기"))).font(.system(size: 13, weight: .semibold)) }
                .padding(.horizontal, 7).frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("뒤로").accessibilityLabel("뒤로")
    }
}

struct SoundPanel: View {
    let model: MovieModel
    @Still private var still
    var body: some View {
        ZStack(alignment: .top) {
            if model.choosing { TonePicker(model: model).transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }
            else { lines.transition(still ? .opacity : .move(edge: .leading).combined(with: .opacity)) }
        }
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: model.choosing)
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: model.layer).font(.system(size: 12.5))
        .onChange(of: [model.pickedSay, model.pickedTune, model.pickedEffect], initial: true) { if let l = model.pickedLayer { model.layer = l } }
    }
    private var lines: some View {
        let free = model.take == nil
        return VStack(spacing: 5) {
            ForEach(model.levels.indices, id: \.self) { i in
                let v = model.levels[i], name = model.sounds[i]
                SoundLine(name: name, symbol: name == L("마이크") ? (v == 0 ? "mic.slash.fill" : "mic.fill") : Loudness.symbol(v), level: v, set: { model.setLevel(i, $0) }, mute: { model.silence(i) }, model: model)
                if model.doubled == i, free { PanelButton(title: L("입힌 목소리만 남기기"), symbol: "mic.slash") { model.setLevel(i, 0) }.padding(.leading, 28).help("녹화할 때의 목소리가 입힌 목소리와 겹쳐 들리지 않게 끕니다") }
            }.modifier(Dim(on: free))
            if let t = model.take { TakeCard(model: model, take: t).padding(.vertical, 3).transition(.opacity) }
            else if model.says.isEmpty { SoundSeat(name: L("목소리"), symbol: "waveform", ask: L("녹음"), icon: "mic.fill", hint: L("영상을 보면서 설명을 입힙니다  V")) { model.record() } }
            else {
                SoundLine(name: L("목소리"), symbol: "waveform", level: model.sayLevel, set: model.setSayLevel, mute: model.silenceSays, model: model, layer: .voice) { voice }
            }
            Group {
                if let t = model.tune {
                    SoundLine(name: L("음악"), symbol: "music.note", level: t.level, set: model.setMusicLevel, mute: model.silenceMusic, model: model, layer: .music) { music(t) }
                } else { SoundSeat(name: L("음악"), symbol: "music.note", ask: L("추가"), icon: "plus", hint: L("음악 파일을 고릅니다. 창에 끌어다 놓아도 됩니다")) { model.chooseMusic() } }
                if model.effects.isEmpty { SoundSeat(name: L("효과음"), symbol: "bell", ask: L("추가"), icon: "plus", hint: L("효과음을 듣고 고릅니다")) { model.choosing = true } }
                else { SoundLine(name: L("효과음"), symbol: "bell", level: model.effectLevel, set: model.setEffectLevel, mute: model.silenceEffects, model: model, layer: .effect) { effects } }
            }.modifier(Dim(on: free))
        }.animation(.easeOut(duration: 0.16), value: model.take == nil)
    }
    private struct Dim: ViewModifier { let on: Bool; func body(content: Content) -> some View { content.disabled(!on).opacity(on ? 1 : 0.45) } }

    // MARK: 펼친 것

    @ViewBuilder private var voice: some View {
        PanelRow(L("다듬기"), help: PanelHelp(name: L("목소리 다듬기"), text: L("주변 잡음을 줄이고 목소리 크기를 고르게 맞춥니다. 원래 녹음은 그대로 남습니다."), popup: model.popup, show: AnyView(VoiceCompare(model: model)), ended: { Compare.shared.stop() })) {
            PanelSwitch(name: L("목소리 다듬기"), on: Binding(get: { model.polished }, set: { model.setPolished($0) }))
        }
        PanelRow(L("마이크")) { MicMenu(model: model) }
        PanelButton(title: model.retakes ? L("재생선부터 다시 녹음") : L("재생선부터 이어 녹음"), symbol: model.retakes ? "arrow.counterclockwise" : "mic.badge.plus", key: "V") { model.record() }.help(model.retakes ? "녹음한 만큼만 바뀝니다" : "지금 자리부터 이어 말합니다")
        if let p = model.spoken.first(where: { $0.say.id == model.pickedSay }) { PanelButton(title: L("고른 목소리 빼기  \(MovieModel.seconds(p.length))"), symbol: "trash", key: "⌫", quiet: true) { model.removeSay(p.say.id) }.transition(.opacity) }
    }
    @ViewBuilder private func music(_ t: Tune) -> some View {
        PanelRow(t.name) { PanelLink(title: L("바꾸기"), symbol: "arrow.left.arrow.right") { model.chooseMusic() } }.help(t.name)
        if model.canHush {
            PanelRow(L("말할 때 작게"), help: PanelHelp(name: L("말할 때 작게"), text: L("목소리가 나오는 동안 음악을 줄였다가, 말이 끝나면 되돌립니다."), popup: model.popup, show: AnyView(DuckPicture()))) {
                PanelSwitch(name: L("말할 때 음악 작게"), on: Binding(get: { t.ducks }, set: { v in model.changeTune { $0.ducks = v } }))
            }
        }
        PanelButton(title: L("음악 빼기"), symbol: "trash", key: model.pickedTune == nil ? nil : "⌫", quiet: true) { model.removeMusic() }
    }
    @ViewBuilder private var effects: some View {
        let all = model.rung
        if all.count > 5 {
            ScrollViewReader { r in
                ScrollView { LazyVStack(spacing: 0) { rows(all) } }.frame(height: 5.5 * EffectItem.height)
                    .onChange(of: model.pickedEffect, initial: true) { _, id in if let id { withAnimation(still ? nil : .easeOut(duration: 0.2)) { r.scrollTo(id) } } }
            }
        } else { VStack(spacing: 0) { rows(all) } }
        if let e = all.first(where: { $0.effect.id == model.pickedEffect })?.effect { EffectTune(model: model, effect: e).transition(.opacity) }
        PanelButton(title: L("효과음 추가"), symbol: "plus") { model.swapping = nil; model.choosing = true }
        PanelButton(title: L("장면에 맞는 소리 넣기"), symbol: "wand.and.stars") { model.fitEffects() }.help("클릭, 줌, 글이 나오는 때에 어울리는 소리를 놓습니다")
    }
    private func rows(_ all: [(effect: Effect, at: Double)]) -> some View { ForEach(all, id: \.effect.id) { EffectItem(model: model, effect: $0.effect, at: $0.at) } }
}

/// 소리 하나. 그림을 누르면 껐다 켜고, 막대로 크기를 맞추고, 오른쪽 화살표로 펼친다.
struct SoundLine<Detail: View>: View {
    let name: String, symbol: String, level: Double, set: (Double) -> Void, mute: () -> Void
    let model: MovieModel
    var layer: MovieModel.Layer?
    @ViewBuilder var detail: () -> Detail
    @LocalState private var over = false
    /// 그림과 화살표가 차지하는 너비.
    static var side: CGFloat { 28 }
    static var tail: CGFloat { 22 }
    var body: some View {
        let open = layer != nil && model.layer == layer && model.take == nil
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Button(action: mute) {
                    SwapIcon(name: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary.opacity(level == 0 ? 0.35 : 0.72)).overlay { if level == 0, !symbol.contains("slash") { Slash() } }
                        .frame(width: Self.side, height: FillSlider.height).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(level == 0 ? "\(name) 켜기" : "\(name) 끄기").accessibilityLabel(level == 0 ? "\(name) 켜기" : "\(name) 끄기").padding(.leading, -7).padding(.trailing, 7)
                FillSlider(name: name, value: Binding(get: { CGFloat(level) }, set: { set(Double($0)) }), range: 0...2, normal: 1, text: { "\(Int(($0 * 100).rounded()))%" }, held: { $0 ? model.beginEdit() : model.endEdit() })
                if let layer {
                    Button { model.layer = open ? nil : layer } label: {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.primary.opacity(over ? 0.85 : 0.5)).rotationEffect(.degrees(open ? 180 : 0)).frame(width: Self.tail, height: FillSlider.height).contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { over = $0 }.padding(.trailing, -6).padding(.leading, 6).help(open ? "접기" : "\(name) 설정 펼치기").accessibilityLabel("\(name) 설정").accessibilityValue(open ? "펼침" : "접힘")
                } else if !(model.says.isEmpty && model.tune == nil && model.effects.isEmpty) {
                    // 화살표가 있는 줄과 막대 길이를 맞춘다.
                    Color.clear.frame(width: Self.tail, height: 1)
                }
            }
            if open { VStack(spacing: 6, content: detail).padding(.leading, Self.side + 6).padding(.trailing, 4).transition(.opacity) }
        }
        .padding(.vertical, open ? 6 : 0).background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.primary.opacity(open ? 0.05 : 0)).padding(.horizontal, -10) }
    }
    /// 꺼진 그림이 따로 없는 것에 긋는 줄.
    private struct Slash: View { var body: some View { Capsule().fill(.primary.opacity(0.6)).frame(width: 1.5, height: 17).rotationEffect(.degrees(-45)) } }
}
extension SoundLine where Detail == EmptyView {
    init(name: String, symbol: String, level: Double, set: @escaping (Double) -> Void, mute: @escaping () -> Void, model: MovieModel) { self.init(name: name, symbol: symbol, level: level, set: set, mute: mute, model: model, layer: nil) { EmptyView() } }
}

/// 아직 넣지 않은 소리의 자리. 줄 어디를 눌러도 된다.
private struct SoundSeat: View {
    let name: String, symbol: String, ask: String, icon: String, hint: String, run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            HStack(spacing: 0) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).frame(width: 28).padding(.leading, -7).padding(.trailing, 7)
                Text(name).padding(.leading, 2)
                Spacer(minLength: 0)
                HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 10.5, weight: .bold)); Text(ask).fontWeight(.semibold) }.font(.system(size: 12)).foregroundStyle(Color.linkText)
                    .padding(.horizontal, 10).frame(height: 26).background(Color.accentColor.opacity(over ? 0.27 : 0.18), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }.frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).help(hint).accessibilityLabel("\(name) \(ask)")
    }
}

/// 줄 오른쪽에 놓는 파란 글자 단추.
struct PanelLink: View {
    let title: String, symbol: String, run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            HStack(spacing: 4) { Image(systemName: symbol).font(.system(size: 10, weight: .bold)); Text(title).fontWeight(.medium) }.font(.system(size: 12)).foregroundStyle(Color.linkText)
                .padding(.horizontal, 7).frame(height: 24).background(Color.accentColor.opacity(over ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).contentShape(Rectangle()).padding(.horizontal, -7)
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
    }
}

/// 넣은 효과음 하나. 누르면 그 장면으로 가고, 올려 두면 하나 더 놓기와 빼기가 나온다.
private struct EffectItem: View {
    let model: MovieModel
    let effect: Effect, at: Double
    @LocalState private var over = false
    static let height: CGFloat = 28
    var body: some View {
        let on = model.pickedEffect == effect.id
        HStack(spacing: 4) {
            icon("play.fill", L("들어 보기")) { Listen.play(effect, model.effectLevel == 0 ? 1 : model.effectLevel) }
            Button { model.pickedEffect = effect.id; model.seek(effect.at) } label: { Text(effect.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).help("이 효과음이 나오는 장면으로 가기")
            if over {
                icon("plus.square.on.square", L("하나 더 놓기")) { model.copyEffect(effect) }
                icon("trash", L("빼기")) { model.removeEffect(effect.id) }
            } else { Text(MovieModel.clock(at - model.trim.start, fine: false)).monospacedDigit().foregroundStyle(.secondary).padding(.trailing, 5) }
        }
        .padding(.horizontal, 3).frame(height: Self.height).background(.primary.opacity(on ? 0.14 : over ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous)).padding(.horizontal, -5)
        .contentShape(Rectangle()).onHover { over = $0 }.accessibilityElement(children: .contain).accessibilityLabel("효과음 \(effect.title)").accessibilityAddTraits(on ? .isSelected : [])
    }
    private func icon(_ symbol: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: symbol == "play.fill" ? 9.5 : 11.5, weight: .medium)).foregroundStyle(.primary.opacity(0.7)).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(name).accessibilityLabel("\(effect.title) \(name)")
    }
}

/// 녹음할 마이크 고르기. 녹음을 기다리는 동안 바꾸면 그 마이크로 다시 시작한다.
struct MicMenu: View {
    let model: MovieModel
    var body: some View {
        Menu {
            ForEach(Microphone.all()) { m in Toggle(m.name, isOn: Binding(get: { MicEar.device(model.micID)?.uniqueID == m.id }, set: { _ in pick(m.id) })) }
            Divider()
            Toggle("영상 소리 들으며 녹음 (이어폰을 낄 때)", isOn: Binding(get: { model.monitors }, set: { model.monitors = $0 })).disabled(model.take != nil)
        } label: {
            HStack(spacing: 5) {
                if model.monitors { Image(systemName: "headphones").font(.system(size: 11)) }
                Text(MicEar.device(model.micID)?.localizedName ?? L("마이크 없음")).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold))
            }.foregroundStyle(.secondary).frame(height: 24).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("녹음할 마이크 고르기").accessibilityLabel("마이크")
    }
    private func pick(_ id: String) {
        guard id != MicEar.device(model.micID)?.uniqueID else { return }
        model.micID = id
        if model.take != nil { model.recital?.cancel(); model.record() }
    }
}

// MARK: 물음표 속의 보기

/// 원래 녹음과 다듬은 것을 같은 자리에서 함께 틀어 두고, 고른 쪽만 들려준다. 듣는 중에 바꾸면 이어서 바뀐다.
@MainActor
final class Compare: ObservableObject {
    static let shared = Compare()
    /// 들려주는 쪽. 다듬은 것이면 true.
    @Published private(set) var side: Bool?
    private var pair: [AVAudioPlayer] = [], key = "", end: Task<Void, Never>?
    static let span = 3.5
    func play(_ s: Say, clean: Bool) {
        guard let c = s.clean else { return }
        if side == clean { stop(); return }
        if side != nil, key == s.file + "\(s.skip)" { side = clean; mix(0.04); return }
        stop()
        guard let a = try? AVAudioPlayer(contentsOf: MusicStore.url(s.file)), let b = try? AVAudioPlayer(contentsOf: MusicStore.url(c)) else { return }
        pair = [a, b]; key = s.file + "\(s.skip)"; side = clean
        let long = min(Self.span, max(0.3, s.length))
        for p in pair { p.prepareToPlay(); p.currentTime = min(s.skip, max(0, p.duration - 0.3)) }
        mix(0)
        let at = a.deviceCurrentTime + 0.05
        if !Listen.silent { for p in pair { p.play(atTime: at) } }
        end = Task { try? await Moment.wait(long + 0.05); if !Task.isCancelled { stop() } }
    }
    private func mix(_ fade: Double) { guard pair.count == 2 else { return }; pair[0].setVolume(side == false ? 1 : 0, fadeDuration: fade); pair[1].setVolume(side == true ? 1 : 0, fadeDuration: fade) }
    func stop() { end?.cancel(); end = nil; pair.forEach { $0.stop() }; pair = []; if side != nil { side = nil } }
}

/// 내 목소리로 전과 뒤를 들어 보는 두 칸.
private struct VoiceCompare: View {
    let model: MovieModel
    @ObservedObject private var compare = Compare.shared
    @LocalState private var waves: [[Float]] = [[], []]
    /// 고른 목소리, 재생선에 있는 목소리, 첫 목소리 차례로 찾는다.
    private var say: Say? {
        let all = model.spoken.filter { $0.say.clean != nil }, u = model.reel.joined(model.time)
        return (all.first { $0.say.id == model.pickedSay } ?? all.first { $0.at <= u && $0.at + $0.length > u } ?? all.first)?.say
    }
    var body: some View {
        if let s = say {
            HStack(spacing: 8) { tile(s, false, L("원래")); tile(s, true, L("다듬은 뒤")) }
                .task(id: s.file + "\(s.skip)") { waves = [await wave(s.file, s), await wave(s.clean ?? s.file, s)] }
        }
    }
    private func tile(_ s: Say, _ clean: Bool, _ name: String) -> some View {
        let on = compare.side == clean
        return Button { model.stopPlaying(); compare.play(s, clean: clean) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Canvas { c, size in
                    let w = waves[clean ? 1 : 0], n = Int(size.width / 4), top = max(0.02, waves.flatMap { $0 }.max() ?? 1)
                    guard !w.isEmpty else { return }
                    var p = Path()
                    for i in 0..<n { let v = CGFloat(w[min(w.count - 1, i * w.count / n)] / top), h = max(1.5, v * size.height); p.addRoundedRect(in: CGRect(x: CGFloat(i) * 4 + 1, y: (size.height - h) / 2, width: 2, height: h), cornerSize: CGSize(width: 1, height: 1)) }
                    c.fill(p, with: .color(clean ? .accentColor : .primary.opacity(0.55)))
                }.frame(height: 26)
                HStack(spacing: 5) { SwapIcon(name: on ? "stop.fill" : "play.fill").font(.system(size: 9)); Text(name).font(.system(size: 11.5, weight: .medium)) }
            }.padding(9).frame(maxWidth: .infinity).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0) }.contentShape(Rectangle())
        }.buttonStyle(.plain).animation(.easeOut(duration: 0.12), value: on).accessibilityLabel("\(name) 듣기")
    }
    private func wave(_ file: String, _ s: Say) async -> [Float] {
        var song = model.songs[file]
        if song == nil, let u = try? MusicStore.url(file) { song = try? await Song.load(u) }
        guard let w = song?.wave else { return [] }
        let a = min(w.count, Int(s.skip / Song.tick)), b = min(w.count, a + max(1, Int(min(Compare.span, s.length) / Song.tick)))
        return Array(w[a..<b])
    }
}

/// 말이 나오는 동안 음악이 낮아지는 그림.
struct DuckPicture: View {
    @Still private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            Canvas { c, size in
                let u = still ? 0.5 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4, n = Int((size.width - 20) / 4)
                /// 말은 가운데 절반에서 나온다.
                func talk(_ x: Double) -> Double { min(1, max(0, min((x - 0.24) / 0.05, (0.76 - x) / 0.05))) }
                for i in 0..<n {
                    let x = Double(i) / Double(n), px = 10 + CGFloat(i) * 4, k = talk(x), past = x <= u ? 1.0 : 0.35
                    let v = k * (0.45 + 0.55 * abs(sin(Double(i) * 1.7) * cos(Double(i) * 0.6))), m = (1 - 0.72 * k) * (0.5 + 0.5 * abs(sin(Double(i) * 0.9 + 1)))
                    if k > 0 { let h = max(2, 18 * v); c.fill(Path(roundedRect: CGRect(x: px, y: 19 - h / 2, width: 2, height: h), cornerRadius: 1), with: .color(.primary.opacity(0.75 * past))) }
                    let h = max(2, 20 * m); c.fill(Path(roundedRect: CGRect(x: px, y: 47 - h / 2, width: 2, height: h), cornerRadius: 1), with: .color(.accentColor.opacity(past)))
                }
            }
        }
        .frame(height: 62).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
    }
}
