import SwiftUI

/// 사진의 빛과 색을 맞추는 옆 패널. 바꾸는 대로 이미지에 보이고, 원본은 그대로 남는다.
struct TonePanel: View {
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    var needs: (CGFloat) -> Void = { _ in }
    @Still private var still

    private var tone: Tone { editor.drawing.tone }
    private static let tile = CGSize(width: 74, height: 52)

    var body: some View {
        SidePanel(title: L("보정"), key: "E", reset: tone.plain ? nil : { editor.setTone(Tone()) }, close: close, needs: needs) {
            if tone.plain, let last = editor.lastTone { PanelChip(name: L("지난 보정"), hint: L("마지막에 쓴 보정을 이 이미지에도")) { editor.setTone(last) }.transition(.opacity) }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) { auto; HoldButton(editor: editor) }
                PanelRule()
                looks
                PanelRule()
                group(L("빛"), [\.light, \.contrast, \.shadows, \.highlights]) {
                    slider(L("밝기"), \.light); slider(L("대비"), \.contrast); slider(L("어두운 곳"), \.shadows); slider(L("밝은 곳"), \.highlights)
                }
                group(L("색"), [\.color, \.warmth]) { slider(L("진하기"), \.color); slider(L("온도"), \.warmth) }
                group(L("선명도"), [\.sharp]) { slider(L("또렷하게"), \.sharp) }
            }.font(.system(size: 12.5))
        }
        .onDisappear { editor.comparing = false; editor.sliding(false) }
    }

    // MARK: 알아서 맞추기

    private var auto: some View {
        let found = editor.autoTone, on = found != nil && found == tone
        return Button { if let found { editor.setTone(on ? Tone() : found) } } label: {
            HStack(spacing: 6) { Image(systemName: "wand.and.stars").font(.system(size: 12, weight: .semibold)); Text(found == nil ? "맞출 것이 없습니다" : "알아서 맞추기").font(.system(size: 12, weight: .semibold)) }
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).frame(maxWidth: .infinity).frame(height: 32)
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.07)), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).disabled(found == nil).opacity(found == nil ? 0.5 : 1)
        .help(found == nil ? "이미 잘 맞거나, 화면 캡처처럼 보정하면 색이 틀어지는 이미지입니다" : on ? "다시 누르면 원본으로 돌아갑니다" : "사진을 살펴 아래의 막대를 맞춥니다. 이어서 직접 고칠 수 있습니다")
        .accessibilityAddTraits(on ? .isSelected : []).animation(still ? nil : .snappy(duration: 0.2), value: on)
    }

    // MARK: 느낌

    private var looks: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.tile.width), spacing: 6), count: 3), spacing: 8) {
            ForEach(Tone.looks.indices, id: \.self) { i in
                let l = Tone.looks[i], on = l.tone == tone
                Button { editor.setTone(l.tone) } label: {
                    VStack(spacing: 4) {
                        ZStack { Color.primary.opacity(0.06); if let t = editor.renderer.look(editor.drawing, i, size: Self.tile) { Image(decorative: t, scale: 2) } }
                            .frame(width: Self.tile.width, height: Self.tile.height).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
                            .scaleEffect(on ? 0.9 : 1)
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.92))
                        Text(l.name).font(.system(size: 10.5, weight: on ? .semibold : .medium)).foregroundStyle(on ? .primary : .secondary)
                    }.contentShape(Rectangle()).animation(still ? nil : .snappy(duration: 0.2), value: on)
                }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).onHover { editor.look($0 ? .tone(l.tone) : nil) }.accessibilityLabel(l.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: 막대

    private func group(_ name: String, _ keys: [WritableKeyPath<Tone, CGFloat>], @ViewBuilder _ content: @escaping () -> some View) -> some View {
        PanelSection(name, reset: keys.contains { tone[keyPath: $0] != 0 } ? { var t = tone; for k in keys { t[keyPath: k] = 0 }; editor.setTone(t) } : nil) { VStack(spacing: 4, content: content) }
    }
    private func slider(_ name: String, _ key: WritableKeyPath<Tone, CGFloat>) -> some View {
        FillSlider(name: name, value: Binding(get: { tone[keyPath: key] }, set: { v in var t = tone; t[keyPath: key] = v; editor.setTone(t) }), range: key == \.sharp ? 0...1 : -1...1, normal: 0,
                   text: { let n = Int(($0 * 100).rounded()); return key != \.sharp && n > 0 ? "+\(n)" : n < 0 ? "−\(-n)" : "\(n)" }, held: { editor.sliding($0) }, middle: key != \.sharp)
    }
}

/// 누르고 있는 동안만 원본을 보여 준다.
private struct HoldButton: View {
    @ObservedObject var editor: Editor
    var body: some View {
        let on = editor.comparing, off = editor.drawing.tone.plain
        Image(systemName: "square.split.2x1").font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: 40, height: 32)
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.07)), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !off { editor.comparing = true } }.onEnded { _ in editor.comparing = false })
            .opacity(off ? 0.4 : 1).help("누르고 있으면 원본이 보입니다  \\")
            .accessibilityElement().accessibilityLabel("원본과 견주기").accessibilityAddTraits(.isButton).accessibilityAction { if !off { editor.comparing.toggle() } }
    }
}
