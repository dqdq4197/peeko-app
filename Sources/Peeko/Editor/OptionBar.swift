import AppKit
import SwiftUI

/// 고른 표시나 지금 도구에 필요한 것만 보여 주는 막대. 필요한 것이 없으면 사라진다.
struct OptionBar: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    @LocalState private var picking = false
    /// 막대 안은 항상 어둡지만 팝업은 창의 라이트/다크를 따른다.
    @Environment(\.colorScheme) private var scheme
    @Still private var still

    /// 같은 값이면 막대를 다시 만들지 않는다.
    private struct Shape: Hashable { var crop = false, privacy = false, color = false, width = false, fill = false, dash = false, selected = false, shadow = false, dim = false, strength = false, image = false, many = false, rim = false, lens = false, pointer = false, styles: Tool? }
    private var shape: Shape? {
        if editor.privacy != nil { return Shape(privacy: true) }
        if editor.tool == .crop { return Shape(crop: true) }
        let t = editor.styledTool, many = !editor.group.isEmpty
        if many, t == .select {   // 섞여 있으면 함께 바꿀 수 있는 것만 보인다.
            let kinds = editor.pickedMarks.map(\.tool)
            return Shape(color: kinds.contains(where: \.hasColor), width: kinds.contains(where: Editor.strokes.contains), fill: kinds.allSatisfy(\.canFill), dash: editor.canDash,
                         selected: true, shadow: kinds.allSatisfy(\.hasShadow), many: true)
        }
        guard t != .select else { return nil }
        // 이미 칠한 형광펜은 상자와 줄이 서로 바뀔 수 없어 모양을 고르지 않는다.
        let picks = !t.variants.isEmpty && !(t == .highlight && !editor.picked.isEmpty)
        return Shape(color: t.hasColor, width: editor.usesWidth && t != .text, fill: t.canFill, dash: editor.canDash, selected: !editor.picked.isEmpty, shadow: t.hasShadow && !(t == .pen && editor.style == 2),
                     dim: t == .spotlight && editor.style != Lens.style, strength: t == .pixelate && editor.style != 2, image: t == .image && !many, many: many, rim: t == .counter || t == .text && (editor.style == 2 || editor.style == 4), lens: t == .spotlight && editor.style == Lens.style, pointer: t == .pointer && !many, styles: picks ? t : nil)
    }
    private static let palette: [(String, Color)] = [
        (L("빨강"), Color(red: 0.95, green: 0.2, blue: 0.2)), (L("주황"), Color(red: 1, green: 0.55, blue: 0.1)), (L("노랑"), Color(red: 1, green: 0.84, blue: 0.1)),
        (L("초록"), Color(red: 0.2, green: 0.75, blue: 0.35)), (L("파랑"), Color(red: 0.15, green: 0.5, blue: 1)), (L("검정"), Color(red: 0.1, green: 0.1, blue: 0.11)), (L("하양"), Color(red: 1, green: 1, blue: 1)),
    ]

    var body: some View {
        VStack(spacing: 8) {
            if shape?.crop == true {
                TiltBar(editor: editor, focus: focus).padding(.horizontal, 8).frame(height: 40).fixedSize().modifier(FloatingBar())
                    .transition(still ? .opacity : .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity).combined(with: .offset(y: 8)))
            }
            ZStack {
            if let s = shape {
                ZStack {
                    if s.privacy { PrivacyBar(editor: editor, focus: focus).transition(Self.swap) } else if s.crop { CropOptions(editor: editor, done: { editor.settleCrop(); focus() }, focus: focus).transition(Self.swap) } else { style(s).transition(Self.swap) }
                }
                .padding(.horizontal, 8).frame(height: 44).fixedSize()
                .modifier(FloatingBar())
                .transition(still ? .opacity : .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity).combined(with: .offset(y: 8)))
            }
            }
        }
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: shape)
    }
    /// 앞 내용이 먼저 사라진 뒤 새 내용이 나와 겹치지 않게 한다.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.07)), removal: .opacity.animation(.easeOut(duration: 0.07)))
    private func focus() { canvas.window?.makeFirstResponder(canvas) }

    /// 어느 도구든 모양, 색, 효과, 다루기의 차례로 놓는다. 막대가 길어지지 않게 새 기능은 그 칸의 팝업에 넣는다.
    private func style(_ s: Shape) -> some View {
        let form = s.styles != nil || s.fill || s.dash || s.width || s.strength || s.dim || s.lens || s.image || s.pointer
        return HStack(spacing: 9) {
            if s.many {
                Text(L("\(editor.group.count)개‖고른 수")).monospacedDigit().contentTransition(still ? .identity : .numericText()).padding(.leading, 6).help("\(editor.group.count)개 선택").accessibilityLabel("\(editor.group.count)개 선택")
                    .animation(still ? nil : .snappy(duration: 0.2), value: editor.group.count).transition(Self.swap)
                if form || s.color { line.transition(Self.swap) }
            }
            if form { shapeSlot(s) }
            if s.color {
                if form { line.transition(Self.swap) }
                colors.transition(Self.swap)
            }
            if s.shadow || s.rim {
                line.transition(Self.swap)
                EffectsPicker(editor: editor, rim: s.rim, shadow: s.shadow, scheme: scheme).transition(Self.swap)
            }
            if s.selected {
                line.transition(Self.swap)
                HStack(spacing: 2) {
                    if s.styles == .arrow { small("arrow.left.arrow.right", L("방향 뒤집기")) { editor.changeSelected { $0.flip() } } }
                    if s.many { AlignMenu(editor: editor, scheme: scheme) }
                    small("plus.square.on.square", L("복제  ⌘D")) { editor.duplicateSelected() }
                    small("trash", L("삭제  ⌫")) { editor.deleteSelected() }
                }.transition(Self.swap)
            }
        }
    }
    @ViewBuilder private func shapeSlot(_ s: Shape) -> some View {
        if let t = s.styles {
            VariantPicker(editor: editor, tool: t).id(t).transition(Self.swap)
            if t == .text { TextPicker(editor: editor, scheme: scheme).transition(Self.swap) }
            if t == .counter, !s.many { NumberStepper(editor: editor, focus: focus).transition(Self.swap) }
        }
        if s.fill { fill.transition(Self.swap) }
        if s.width { width(line: s.dash && !s.fill).transition(Self.swap) }
        if s.strength { strength.transition(Self.swap) }
        if s.dim { dim.transition(Self.swap) }
        if s.lens { power.transition(Self.swap) }
        if s.pointer { pointerSize.transition(Self.swap) }
        if s.image { ImageOptions(editor: editor).transition(Self.swap) }
    }
    private var strength: some View {
        slide("circle.grid.3x3", "circle.grid.2x2", L("세기  [  ]"), Binding(get: { editor.strength }, set: { editor.strength = $0 }), 0...1)
    }
    private var dim: some View {
        slide("sun.max", "moon.fill", L("바깥 어둡기"), Binding(get: { editor.drawing.dim }, set: { v in editor.changeBackdrop { $0.dim = v } }), 0.2...0.9)
    }
    /// 짚는 곳은 그대로 두고 크기만 바꾼다. 찍을 때의 크기 가까이에서는 1배로 붙는다.
    private var pointerSize: some View {
        let now = editor.selectedMark?.pointerSize ?? 1
        let value = Binding<CGFloat>(get: { log2(min(4, max(0.5, now))) }, set: { v in let k: CGFloat = abs(v) < 0.08 ? 1 : exp2(v); editor.changeSelected { $0.resizePointer(k) } })
        return HStack(spacing: 2) {
            slide("minus", "plus", L("포인터 크기"), value, -1...2)
            Text(String(format: L("%.1f배"), now)).monospacedDigit().frame(width: 40, alignment: .trailing).padding(.trailing, 4).accessibilityHidden(true)
        }
    }
    private var power: some View {
        HStack(spacing: 2) {
            slide("minus.magnifyingglass", "plus.magnifyingglass", L("배율  [  ]"), Binding(get: { editor.power }, set: { editor.setPower($0) }), Lens.powers)
            Text(String(format: L("%.1f배"), editor.power)).monospacedDigit().frame(width: 40, alignment: .trailing).padding(.trailing, 4).accessibilityHidden(true)
        }
    }
    private func slide(_ low: String, _ high: String, _ name: String, _ value: Binding<CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: low).foregroundStyle(.white.opacity(0.6))
            Slider(value: value, in: range).frame(width: 110).controlSize(.small).tint(.white.opacity(0.8)).accessibilityLabel(name)
            Image(systemName: high).foregroundStyle(.white.opacity(0.6))
        }.font(.system(size: 12)).padding(.horizontal, 4).help(name)
    }
    private var line: some View { Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: 20) }

    private func same(_ c: Color) -> Bool {
        guard let a = NSColor(c).usingColorSpace(.sRGB), let b = NSColor(editor.color).usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent) < 0.02
    }
    private var colors: some View {
        let picked = Self.palette.firstIndex { same($0.1) }
        return HStack(spacing: 1) {
            ForEach(Self.palette.indices, id: \.self) { i in
                swatch(Self.palette[i].0, picked == i) { Circle().fill(Self.palette[i].1) } action: { editor.color = Self.palette[i].1 }
            }
            swatch(L("다른 색…"), picked == nil) {
                ZStack {
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                    if picked == nil { Circle().fill(editor.color).padding(3.5) }
                }
            } action: { picking.toggle() }
                .popup($picking, .top, editor) { ColorPalette(color: $editor.color).foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
        }
    }
    private func swatch(_ name: String, _ on: Bool, @ViewBuilder _ content: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            content().overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1))
                .frame(width: 17, height: 17).scaleEffect(on ? 0.88 : 1)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2).frame(width: 23, height: 23).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.7))
                .frame(width: 27, height: 30).contentShape(Rectangle())
                .animation(still ? nil : .snappy(duration: 0.2), value: on)
        }.buttonStyle(BarButtonStyle(fill: 0)).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func width(line: Bool) -> some View {
        HStack(spacing: line ? 3 : 6) {
            // 실제 굵기를 눈으로 가늠할 수 있게 점 크기로 보여 준다.
            if line { dash } else { Circle().fill(.white).frame(width: editor.thickness + 2, height: editor.thickness + 2).frame(width: 16, height: 20) }
            Slider(value: $editor.thickness, in: 2...12).frame(width: line ? 56 : editor.styledTool.canFill ? 44 : 66)   // 칸이 많은 사각형도 가장 작은 창에 들어가게
               .controlSize(.small).tint(.white.opacity(0.8))
                .accessibilityLabel(editor.styledTool == .counter ? "크기" : "굵기")
        }.help(editor.styledTool == .counter ? "크기  [  ]" : "굵기  [  ]")
    }
    private var fill: some View {
        HStack(spacing: 2) {
            // 채운 모양에는 점선이 없어서 넷 가운데 하나를 고른다.
            Segments(count: 4, selected: editor.fillKind, cell: 28, name: { [L("테두리만"), L("점선 테두리"), L("비치게 채우기"), L("꽉 채우기")][$0] }, pick: { editor.pickFill($0) }) { i in
                FillIcon(kind: i, round: editor.styledTool == .ellipse)
            }
        }
    }
    /// 굵기 앞에서 지금 선을 보여 주는 단추. 누르면 이은 선과 점선이 바뀐다.
    private var dash: some View {
        Button { editor.dash.toggle() } label: {
            MarkIcon(mark: Self.stroke(editor.dash, editor.thickness), width: 30).frame(height: 30).contentShape(Rectangle())
                .id(editor.dash).transition(.opacity)
        }
        .buttonStyle(BarButtonStyle(fill: editor.dash ? 0.2 : 0.09)).help(editor.dash ? "이은 선으로 바꾸기" : "점선으로 바꾸기")
        .accessibilityLabel("점선").accessibilityAddTraits(editor.dash ? .isSelected : [])
        .animation(still ? nil : .easeOut(duration: 0.15), value: editor.dash)
    }
    static func stroke(_ dash: Bool, _ thickness: CGFloat) -> Mark {
        let w = 1.4 + thickness * 0.2   // 굵기를 따라가되 점선의 사이가 보일 만큼만
        var m = Mark(tool: .line, start: CGPoint(x: 4 + w / 2, y: 14), end: CGPoint(x: 26 - w / 2, y: 14), color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), width: w)
        m.dash = dash
        return m
    }
    private func small(_ symbol: String, _ name: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: on ? 0.2 : 0)).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 고른 칸이 미끄러져 옮겨 가는 작은 고르기 막대.
struct Segments<Content: View>: View {
    let count: Int, selected: Int?
    var tint = Color.white, cell: CGFloat? = 32
    let name: (Int) -> String, pick: (Int) -> Void
    @ViewBuilder let content: (Int) -> Content
    @Namespace private var space
    @Still private var still

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<count, id: \.self) { i in
                let on = selected == i
                Button { pick(i) } label: {
                    content(i).frame(width: cell).frame(maxWidth: cell == nil ? .infinity : nil).frame(height: cell == nil ? 24 : 28).opacity(on ? 1 : 0.65)
                        .background { if on { RoundedRectangle(cornerRadius: 8).fill(tint.opacity(tint == .white ? 0.2 : 0.13)).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0, tint: tint)).help(name(i)).accessibilityLabel(name(i)).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .animation(still ? nil : .snappy(duration: 0.22), value: selected)
    }
}

private struct VariantPicker: View {
    @ObservedObject var editor: Editor
    let tool: Tool
    var body: some View {
        let all = tool.variants
        Segments(count: all.count, selected: all.firstIndex { $0.value == editor.style }, cell: tool == .rect || tool == .text ? 28 : 32, name: { all[$0].name }, pick: { editor.style = all[$0].value }) { i in
            if tool == .rect { CornerIcon(round: all[i].value == 1) } else if tool == .text, all[i].value == 3 { SwipeIcon() } else if let symbol = all[i].symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) } else { MarkIcon(mark: Self.sample(tool, all[i].value), width: tool == .text ? 28 : 32) }
        }
    }
    static func sample(_ tool: Tool, _ style: Int) -> Mark {
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        var m = Mark(tool: tool, start: CGPoint(x: 6, y: 6), end: CGPoint(x: 26, y: 22), color: white, width: style == 3 ? 1.9 : 2)
        m.style = style
        switch tool {
        case .pen:
            m.points = (0...20).map { let t = CGFloat($0) / 20; return CGPoint(x: 5 + 22 * t, y: 14 + 5.5 * sin(t * 2 * .pi)) }
            if style == 1 { m.width = 3.4; m.weights = (0...20).map { 0.45 + 1.05 * pow(sin(CGFloat($0) / 20 * .pi), 2) } }
            if style == 2 { m.width = 1.7 }
        case .rect: m.start = CGPoint(x: 7.5, y: 7.5); m.end = CGPoint(x: 24.5, y: 20.5); if style == 1 { m.width = 2 }
        case .arrow: if style == 1 { m.bend = CGPoint(x: 0, y: 0.26) }
        case .text:
            m.text = L("가"); m.width = style >= 2 ? 2 : 2.5; m.start = style >= 2 ? CGPoint(x: 8.5, y: 9.8) : CGPoint(x: 7, y: 8.8)
            if style == 5 { m.text = "⌘"; m.start.x = 4; m.width = 2.1 }
        case .counter: m.number = 1; m.width = 2.2; m.start = CGPoint(x: 16, y: 14)
        default: break
        }
        return m
    }
}

/// 사각형의 한 모서리만 크게 보여 준다. 사각형을 통째로 그리면 채우기 그림과 비슷해 보인다.
private struct CornerIcon: View {
    let round: Bool
    var body: some View {
        let bend = Path { p in
            p.move(to: CGPoint(x: 2, y: 15)); if round { p.addLine(to: CGPoint(x: 2, y: 12)); p.addArc(tangent1End: CGPoint(x: 2, y: 2), tangent2End: CGPoint(x: 12, y: 2), radius: 10) } else { p.addLine(to: CGPoint(x: 2, y: 2)) }
            p.addLine(to: CGPoint(x: 15, y: 2))
        }
        bend.stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .miter)).frame(width: 16, height: 16)
    }
}
/// 형광펜이 글자 아래쪽을 옆으로 지나간 모습. 상자들과 헷갈리지 않게 한다.
private struct SwipeIcon: View {
    var body: some View {
        Text("가").font(.system(size: 14, weight: .bold)).frame(width: 28, height: 28)
            .background(alignment: .bottom) { RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.5)).frame(width: 24, height: 8).rotationEffect(.degrees(-3)).padding(.bottom, 5) }
    }
}
/// 안쪽을 어떻게 칠하는지. 타원을 다룰 때는 동그랗다.
private struct FillIcon: View {
    let kind: Int, round: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? 8 : 3.5, style: round ? .circular : .continuous)
        ZStack {
            if kind == 3 { shape.fill(.white) } else {
                if kind == 2 { shape.fill(.white.opacity(0.5)) }
                shape.strokeBorder(.white, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: kind == 1 ? [2.4, 3.6] : [], dashPhase: 1.2))
            }
        }.frame(width: 16, height: 16)
    }
}

/// 실제로 그려질 모양을 작게 보여 준다.
private struct MarkIcon: View {
    let mark: Mark
    var width: CGFloat = 32
    var body: some View {
        Canvas { context, size in
            context.withCGContext { ctx in
                ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
                Renderer.paint(mark, in: ctx)
            }
        }.frame(width: width, height: 28)
    }
}

/// 고른 번호나 다음에 놓을 번호.
private struct NumberStepper: View {
    @ObservedObject var editor: Editor
    let focus: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            step("minus", L("번호 줄이기"), -1).disabled(editor.shownNumber <= 0)
            TextField("번호", value: Binding(get: { editor.shownNumber }, set: { if $0 != editor.shownNumber { editor.setNumber($0) } }), format: .number.grouping(.never))
                .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden().frame(width: 30, height: 28).onSubmit(focus)
                .accessibilityLabel(editor.selectedMark == nil ? "다음 번호" : "번호")
            step("plus", L("번호 늘리기"), 1)
        }
        .padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .help(editor.selectedMark == nil ? "다음에 놓을 번호" : "이 표시의 번호")
    }
    private func step(_ symbol: String, _ name: String, _ d: Int) -> some View {
        Button { editor.setNumber(editor.shownNumber + d) } label: { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).frame(width: 22, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).accessibilityLabel(name)
    }
}
