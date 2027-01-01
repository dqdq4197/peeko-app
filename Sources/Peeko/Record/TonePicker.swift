import AVFoundation
import SwiftUI

extension MovieModel {
    /// 자리와 설정은 그대로 두고 소리만 다시 고른다.
    func replace(_ e: Effect) { guard progress == nil, take == nil else { return }; if side != .sound { open(.sound) }; pickedEffect = e.id; layer = .effect; choosing = true; swapping = e.id }
}

/// 효과음 고르기. 누르면 장면과 함께 들리고, +나 두 번 누르기로 넣거나 시간 줄로 끌어다 놓는다.
/// 첫 화면에는 지금 장면에 어울리는 것과 최근에 쓴 것만 두고, 나머지는 쓰임새로 들어간다.
struct TonePicker: View {
    let model: MovieModel
    @LocalState private var words = ""
    @LocalState private var stars = StarTones.all
    @LocalState private var recent = RecentTones.all
    @LocalState private var hovers = Sfx.defaults.bool(forKey: TonePicker.hoverKey)
    @FocusState private var typing: Bool
    static let star = "★", hoverKey = "hoverTones"
    private static let two = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            search
            if !words.isEmpty { some(Sfx.find(words), L("맞는 소리가 없습니다.")) }
            else if let g = model.shelf { some(g == Self.star ? Sfx.find("", only: stars) : Sfx.find("", in: g), L("소리 옆의 별을 누르면 여기에 모입니다.")) }
            else { home }
        }.onChange(of: model.shelf) { words = "" }
    }
    @ViewBuilder private var home: some View {
        let old = model.effects.first { $0.id == model.swapping }
        if let old, let t = Sfx.of(old.file) { part(L("비슷한 소리"), t.alike) }
        else { part(model.spotlight?.name ?? L("추천 소리"), Self.named(Beat.picks(model.spotlight?.kind))) }
        if old == nil { PanelButton(title: L("모든 장면에 한 번에 넣기"), symbol: "wand.and.stars", main: true) { model.fitEffects() }.help("클릭, 줌, 글이 나오는 때에 어울리는 소리를 놓습니다") }
        if !recent.isEmpty { part(L("최근에 넣은 소리"), Self.named(recent)) }
        PanelSection(L("쓰임새")) {
            LazyVGrid(columns: Self.two, spacing: 6) {
                if !stars.isEmpty { shelf(Self.star, L("즐겨찾기"), "star", stars.count) }
                ForEach(Sfx.groups, id: \.self) { g in shelf(g, g, Sfx.icon(g), Sfx.find("", in: g).count) }
            }
        }
        PanelRow(L("마우스를 올리면 듣기")) { PanelSwitch(name: L("마우스를 올리면 듣기"), on: Binding(get: { hovers }, set: { hovers = $0; Sfx.defaults.set($0, forKey: Self.hoverKey) })) }
    }
    private static func named(_ ids: [String]) -> [Sfx] { ids.compactMap { Sfx.of(Sfx.mark + $0) } }
    private func part(_ name: String, _ all: [Sfx]) -> some View { PanelSection(name) { grid(all) } }
    private func grid(_ all: [Sfx]) -> some View {
        LazyVGrid(columns: Self.two, spacing: 6) {
            ForEach(all) { t in
                ToneTile(model: model, tone: t, starred: stars.contains(t.id), hovers: hovers) { if stars.remove(t.id) == nil { stars.insert(t.id) }; StarTones.all = stars } add: { model.choose(t); recent = RecentTones.all }
            }
        }
    }
    @ViewBuilder private func some(_ all: [Sfx], _ none: String) -> some View { if all.isEmpty { PanelHint(none).padding(.vertical, 12) } else { grid(all) } }
    private func shelf(_ id: String, _ name: String, _ symbol: String, _ count: Int) -> some View { ToneShelf(name: name, symbol: symbol, count: count) { model.endSample(); model.shelf = id } }
    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField("효과음 찾기", text: $words).textFieldStyle(.plain).focused($typing).onExitCommand { if words.isEmpty { typing = false } else { words = "" } }
            if !words.isEmpty { Button { words = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("지우기") }
        }
        .padding(.horizontal, 9).frame(height: 30).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).opacity(typing ? 1 : 0) }
        .contentShape(Rectangle()).onTapGesture { typing = true }
    }
}

/// 쓰임새 하나로 들어가는 칸.
private struct ToneShelf: View {
    let name: String, symbol: String, count: Int, run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.effect).frame(width: 18)
                Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal, 9).frame(height: 38).background(.primary.opacity(over ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
    }
}

/// 고를 소리 하나.
struct ToneTile: View {
    let model: MovieModel
    let tone: Sfx, starred: Bool, hovers: Bool, star: () -> Void, add: () -> Void
    @LocalState private var over = false
    @LocalState private var beat = 0
    @LocalState private var wait: Task<Void, Never>?
    @LocalState private var pressed = Date.distantPast
    @Still private var still
    static let height: CGFloat = 54
    private func hear() { wait?.cancel(); beat += 1; model.audition(tone) }
    private func put() { wait?.cancel(); add() }
    var body: some View {
        let swaps = model.swapping != nil
        VStack(alignment: .leading, spacing: 2) {
            Text(tone.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail).frame(height: 18)
            HStack(spacing: 0) {
                ToneWave(wave: tone.wave).frame(height: 18).foregroundStyle(over ? AnyShapeStyle(Color.effect) : AnyShapeStyle(.primary.opacity(0.35)))
                icon(starred ? "star.fill" : "star", starred ? L("즐겨 쓰는 소리에서 빼기") : L("즐겨 쓰는 소리에 넣기"), starred ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary.opacity(0.45)), star).opacity(over || starred ? 1 : 0)
                icon(swaps ? "checkmark" : "plus", swaps ? L("이 소리로 바꾸기") : L("넣기"), AnyShapeStyle(Color.linkText), put).opacity(over ? 1 : 0.55)
            }
        }
        .keyframeAnimator(initialValue: 1.0, trigger: beat) { v, s in v.scaleEffect(still ? 1 : s) } keyframes: { _ in CubicKeyframe(0.96, duration: 0.07); SpringKeyframe(1, duration: 0.3, spring: .bouncy) }
        .padding(.leading, 9).padding(.trailing, 2).frame(height: Self.height).frame(maxWidth: .infinity)
        .background(over ? AnyShapeStyle(Color.effect.opacity(0.18)) : AnyShapeStyle(.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        .onHover { on in
            over = on; wait?.cancel()
            if on, hovers { wait = Task { try? await Moment.wait(0.25); if !Task.isCancelled { hear() } } }
        }
        .onTapGesture { let now = Date(); if now.timeIntervalSince(pressed) < NSEvent.doubleClickInterval { pressed = .distantPast; put() } else { pressed = now; hear() } }.help(swaps ? "눌러서 듣고, 두 번 눌러 바꾸기" : "눌러서 듣고, 두 번 누르거나 끌어서 넣기")
        .onDisappear { wait?.cancel() }
        .onDrag { model.endSample(); MusicDrop.carried = tone.url; return NSItemProvider(object: tone.url as NSURL) } preview: {
            Text(tone.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28).background(Color.effect, in: Capsule())
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(tone.name).accessibilityValue(MovieModel.seconds(tone.seconds)).accessibilityHint("눌러서 듣기").accessibilityAddTraits(.isButton)
        .accessibilityAction { hear() }.accessibilityAction(named: swaps ? Text("이 소리로 바꾸기") : Text("넣기")) { put() }.accessibilityAction(named: starred ? Text("즐겨 쓰는 소리에서 빼기") : Text("즐겨 쓰는 소리에 넣기"), star)
    }
    private func icon(_ symbol: String, _ name: String, _ color: AnyShapeStyle, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 11.5, weight: .bold)).foregroundStyle(color).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(name)
    }
}

private struct ToneWave: View {
    let wave: [Float]
    var body: some View {
        Canvas { c, size in
            let step = size.width / CGFloat(max(1, wave.count)); var p = Path()
            for (i, v) in wave.enumerated() { let h = max(1.2, CGFloat(v) * size.height); p.addRoundedRect(in: CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: 1.2, height: h), cornerSize: CGSize(width: 0.6, height: 0.6)) }
            c.fill(p, with: .foreground)
        }.accessibilityHidden(true)
    }
}

/// 고른 효과음 하나의 크기와 높낮이, 서서히. 놓으면 바뀐 소리를 들려준다.
struct EffectTune: View {
    let model: MovieModel, effect: Effect
    private func held(_ down: Bool) {
        if down { model.stopPlaying(); model.beginEdit(); return }
        model.endEdit()
        if let e = model.effects.first(where: { $0.id == effect.id }) { Listen.play(e, model.effectLevel == 0 ? 1 : model.effectLevel) }
    }
    private func bar(_ name: String, _ v: Double, _ r: ClosedRange<CGFloat>, _ normal: CGFloat, middle: Bool = false, text: @escaping (CGFloat) -> String, _ set: @escaping (inout Effect, Double) -> Void) -> some View {
        FillSlider(name: name, value: Binding(get: { CGFloat(v) }, set: { n in model.changeEffect(effect.id) { set(&$0, Double(n)) } }), range: r, normal: normal, text: text, held: held, middle: middle)
    }
    private func time(_ v: CGFloat) -> String { v < 0.005 ? L("없음") : MovieModel.seconds(Double(v)) }
    var body: some View {
        VStack(spacing: 5) {
            bar(L("크기"), effect.level ?? 1, 0...2, 1, text: { "\(Int(($0 * 100).rounded()))%" }) { $0.level = ($1 * 20).rounded() / 20 }
            bar(L("높낮이"), effect.pitch ?? 0, -12...12, 0, middle: true, text: { let n = Int($0.rounded()); return n > 0 ? "+\(n)" : "\(n)" }) { $0.pitch = $1.rounded() }
            bar(L("서서히 커지기"), effect.rise ?? 0, 0...1, 0, text: time) { $0.rise = ($1 * 20).rounded() / 20 }
            bar(L("서서히 작아지기"), effect.fall ?? 0, 0...1, 0, text: time) { $0.fall = ($1 * 20).rounded() / 20 }
            PanelButton(title: L("다른 소리로 바꾸기"), symbol: "arrow.left.arrow.right") { model.replace(effect) }
        }.padding(.top, 4)
    }
}
