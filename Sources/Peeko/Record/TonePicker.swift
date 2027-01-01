import AVFoundation
import SwiftUI

extension MovieModel {
    /// 자리와 설정은 그대로 두고 소리만 다시 고른다.
    func replace(_ e: Effect) { guard progress == nil, take == nil else { return }; if side != .sound { open(.sound) }; pickedEffect = e.id; layer = .effect; choosing = true; swapping = e.id }
}

/// 효과음 고르기. 누르면 들리고, +로 넣거나 시간 줄로 끌어다 놓는다.
struct TonePicker: View {
    let model: MovieModel
    /// 고른 묶음. 빈 글자는 전체, 별은 즐겨 쓰는 것이다.
    @LocalState private var group = ""
    @LocalState private var words = ""
    @LocalState private var stars = StarTones.all
    @FocusState private var typing: Bool
    static let star = "★"
    private var shown: [Sfx] { Sfx.find(words, in: group.isEmpty || group == Self.star ? nil : group, only: group == Self.star ? stars : nil) }

    var body: some View {
        let all = shown
        VStack(alignment: .leading, spacing: 10) {
            if model.swapping == nil { PanelButton(title: L("장면에 맞는 소리 넣기"), symbol: "wand.and.stars", main: true) { model.fitEffects() }.help("클릭, 줌, 글이 나오는 때에 어울리는 소리를 놓습니다") }
            search
            Chips(spacing: 5) {
                chip("", L("전체")); chip(Self.star, Self.star).accessibilityLabel("즐겨 쓰는 소리")
                ForEach(Sfx.groups, id: \.self) { chip($0, $0) }
            }
            if all.isEmpty {
                PanelHint(group == Self.star && words.isEmpty ? L("소리 옆의 별을 누르면 여기에 모입니다.") : L("맞는 소리가 없습니다.")).padding(.vertical, 12)
            } else {
                LazyVStack(spacing: 1) {
                    ForEach(all) { t in ToneRow(model: model, tone: t, starred: stars.contains(t.id)) { if stars.remove(t.id) == nil { stars.insert(t.id) }; StarTones.all = stars } }
                }
            }
        }
    }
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
    private func chip(_ id: String, _ name: String) -> some View {
        let on = group == id
        return Button { group = id } label: {
            Text(name).font(.system(size: 11.5, weight: on ? .semibold : .medium)).foregroundStyle(.primary.opacity(on ? 1 : 0.75)).padding(.horizontal, 9).frame(height: 25)
                .background(.primary.opacity(on ? 0.17 : 0.06), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 너비에 맞춰 줄을 바꾸는 작은 칸들.
struct Chips: SwiftUI.Layout {
    var spacing: CGFloat = 5
    private func spots(_ width: CGFloat, _ all: LayoutSubviews) -> (at: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, wide: CGFloat = 0, out: [CGPoint] = []
        for v in all {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += tall + spacing; tall = 0 }
            out.append(CGPoint(x: x, y: y)); x += s.width + spacing; tall = max(tall, s.height); wide = max(wide, x - spacing)
        }
        return (out, CGSize(width: wide, height: y + tall))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize { spots(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        for (v, p) in zip(subviews, spots(r.width, subviews).at) { v.place(at: CGPoint(x: r.minX + p.x, y: r.minY + p.y), proposal: .unspecified) }
    }
}

/// 고를 소리 하나.
struct ToneRow: View {
    let model: MovieModel
    let tone: Sfx, starred: Bool, star: () -> Void
    @LocalState private var over = false
    @LocalState private var beat = 0
    @Still private var still
    static let height: CGFloat = 32
    private var level: Double { model.effectLevel == 0 ? 1 : model.effectLevel }
    var body: some View {
        let swaps = model.swapping != nil
        HStack(spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: "play.fill").font(.system(size: 8.5)).foregroundStyle(.primary.opacity(over ? 0.8 : 0.35)).frame(width: 12)
                Text(tone.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                ToneWave(wave: tone.wave).frame(width: 46, height: 18).foregroundStyle(over ? AnyShapeStyle(Color.effect) : AnyShapeStyle(.primary.opacity(0.35)))
            }.keyframeAnimator(initialValue: 1.0, trigger: beat) { v, s in v.scaleEffect(still ? 1 : s, anchor: .leading) } keyframes: { _ in CubicKeyframe(0.97, duration: 0.07); SpringKeyframe(1, duration: 0.3, spring: .bouncy) }
            icon(starred ? "star.fill" : "star", starred ? L("즐겨 쓰는 소리에서 빼기") : L("즐겨 쓰는 소리에 넣기"), starred ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary.opacity(0.4)), star).opacity(over || starred ? 1 : 0)
            icon(swaps ? "checkmark" : "plus", swaps ? L("이 소리로 바꾸기") : L("재생선 자리에 넣기"), AnyShapeStyle(Color.linkText)) { model.stopPlaying(); model.addEffect(tone) }
        }
        .padding(.leading, 6).padding(.trailing, 2).frame(height: Self.height).background(.primary.opacity(over ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle()).padding(.horizontal, -6)
        .onHover { over = $0 }.onTapGesture { beat += 1; model.stopPlaying(); Listen.play(tone.file, level) }.help(MovieModel.seconds(tone.seconds))
        .onDrag { MusicDrop.carried = tone.url; return NSItemProvider(object: tone.url as NSURL) } preview: {
            Text(tone.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28).background(Color.effect, in: Capsule())
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(tone.name).accessibilityValue(MovieModel.seconds(tone.seconds)).accessibilityHint("눌러서 듣기").accessibilityAddTraits(.isButton)
        .accessibilityAction { Listen.play(tone.file, level) }.accessibilityAction(named: swaps ? Text("이 소리로 바꾸기") : Text("재생선 자리에 넣기")) { model.addEffect(tone) }.accessibilityAction(named: starred ? Text("즐겨 쓰는 소리에서 빼기") : Text("즐겨 쓰는 소리에 넣기"), star)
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
