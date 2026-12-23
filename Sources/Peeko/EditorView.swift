import AppKit
import SwiftUI

/// 위에는 도구, 아래에는 지금 도구에 필요한 옵션만 띄운다.
struct EditorView: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    let copy: () -> Void, save: () -> Void, pin: () -> Void, saveProject: () -> Void
    var saveAs: () -> Void = {}, openExport: () -> Void = {}
    var room: PanelRoom?
    @ObservedObject var bar = TitleBar()
    @LocalState private var exporting = false

    enum Item: Hashable { case tool(Tool), privacy, insert, export, backdrop, undo, redo, project, pin, copy, save }
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var mark
    @LocalState private var frames: [Item: CGRect] = [:]
    @LocalState private var hovered: Item?
    @LocalState private var tip: Item?
    @LocalState private var tipWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    CanvasHost(canvas: canvas, editor: editor)
                    GlassGroup { BottomBars {
                    OptionBar(editor: editor, canvas: canvas).padding(.bottom, 16)
                    // 패널이 열려 좁을 때 표시를 고르면 옵션 막대에 자리를 내준다.
                    if !(editor.showsBackdrop && !editor.picked.isEmpty) {
                        ZoomBar(editor: editor, canvas: canvas).padding(.trailing, 16).padding(.bottom, 20).transition(.opacity)
                    }
                    } }
                }
                if editor.showsBackdrop {
                    BackdropPanel(editor: editor, presets: editor.presets, close: { editor.showsBackdrop = false; canvas.window?.makeFirstResponder(canvas) },
                                  needs: { if editor.showsBackdrop { room?.fit(content: $0 + 47) } })
                        .transition(still ? .opacity : .move(edge: .trailing))
                }
            }
            .clipped()
            .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.3), value: editor.showsBackdrop)
            .animation(.easeOut(duration: 0.15), value: editor.picked.isEmpty)
            .onChange(of: editor.showsBackdrop) { _, on in if !on { room?.restore() } }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .topLeading) { tipView }
        .coordinateSpace(.named("editor"))
        .task(id: hovered) {
            // 처음에는 잠깐 기다렸다가 보이고, 보이는 동안에는 옆 버튼으로 바로 옮겨 간다.
            try? await Task.sleep(for: .milliseconds(hovered == nil ? 120 : tip == nil ? 450 : 0))
            if !Task.isCancelled { tip = hovered }
        }
    }

    // MARK: 도구 막대

    private static let groups: [[Tool]] = [[.select], [.arrow, .line, .pen, .rect, .ellipse], [.text, .counter, .highlight], [.pixelate, .spotlight]]

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                button(.undo, "arrow.uturn.backward") { editor.undo() }.keyboardShortcut("z").disabled(!editor.canUndo)
                button(.redo, "arrow.uturn.forward") { editor.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(Self.groups, id: \.self) { group in cluster {
                    ForEach(group, id: \.self, content: toolButton)
                    if group.contains(.pixelate) { button(.privacy, "eye.slash", on: editor.privacy != nil) { canvas.togglePrivacy() } }
                } }
                cluster {
                    toolButton(.crop)
                    button(.insert, "photo.badge.plus") { canvas.chooseImages() }
                    button(.backdrop, "photo.artframe", on: editor.showsBackdrop || editor.drawing.backdrop != nil) { canvas.commitText(); editor.toggleBackdrop() }
                }
            }
            HStack(spacing: 2) {
                button(.project, "square.and.arrow.down.on.square", action: saveProject).keyboardShortcut("s", modifiers: [.command, .shift])
                button(.pin, "pin", action: pin)
                button(.copy, "doc.on.doc", action: copy).keyboardShortcut("c")
                HStack(spacing: 0) {
                    Button(action: save) {
                        Text("저장").font(.system(size: 12.5, weight: .semibold)).padding(.leading, 13).padding(.trailing, 9).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(BarButtonStyle(fill: 0) { hover(.save, $0) }).keyboardShortcut("s")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[.save] = $0 }
                    Capsule().fill(.white.opacity(0.3)).frame(width: 1, height: 14)
                    Button { tip = nil; hovered = nil; openExport(); exporting = true } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).rotationEffect(.degrees(exporting ? 180 : 0)).frame(width: 23, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(BarButtonStyle(fill: 0) { hover(.export, $0) }).accessibilityLabel("형식과 크기")
                    .animation(still ? nil : .snappy(duration: 0.22), value: exporting)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[.export] = $0 }
                    .popup($exporting, .bottom, editor) {
                        ExportPanel(exporter: editor.exporter, save: { exporting = false; save() }, saveAs: { exporting = false; saveAs() })
                            .onDisappear { editor.exporter.close() }
                    }
                }
                .foregroundStyle(.white).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 6)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, bar.leading).padding(.trailing, 12).frame(height: TitleBar.height)
        .background(WindowDragArea())
        .animation(still ? nil : .snappy(duration: 0.25), value: bar.leading)
    }
    private func cluster(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 1, content: content).padding(2).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }
    private func toolButton(_ tool: Tool) -> some View {
        let on = editor.tool == tool
        return Button { tip = nil; canvas.pick(tool) } label: {
            ToolIcon(tool: tool, lens: tool == .spotlight && editor.drawsLens)
                .foregroundStyle(on ? .white : .primary.opacity(0.8))
                .frame(width: 32, height: 28)
                .background {
                    // 고른 표시가 새 도구로 미끄러져 간다.
                    if on { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor).matchedGeometryEffect(id: "tool", in: mark) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary) { hover(.tool(tool), $0) })
        .animation(still ? nil : .snappy(duration: 0.24), value: editor.tool)
        .accessibilityLabel(Self.label(.tool(tool)).name).accessibilityAddTraits(on ? .isSelected : [])
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[.tool(tool)] = $0 }
    }
    private func button(_ item: Item, _ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button { tip = nil; action() } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.accentColor : .primary.opacity(0.8))
                .frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: on ? 0.09 : 0, tint: .primary) { hover(item, $0) })
        .accessibilityLabel(Self.label(item).name)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[item] = $0 }
    }

    // MARK: 이름표

    private func hover(_ item: Item, _ on: Bool) { if on { hovered = item } else if hovered == item { hovered = nil } }
    static func label(_ i: Item) -> (name: String, key: String) {
        switch i {
        case .tool(.spotlight): ("스포트라이트 · 돋보기", Tool.spotlight.key.name)   // 돋보기가 이 안에 있음을 알린다.
        case .tool(let t): (t.title, t.key.name)
        case .privacy: ("개인정보 찾기", "⇧M")
        case .insert: (Tool.image.title, Tool.image.key.name)
        case .export: ("형식과 크기", "")
        case .backdrop: ("배경", "B")
        case .undo: ("실행 취소", "⌘Z")
        case .redo: ("다시 실행", "⇧⌘Z")
        case .project: ("다시 편집할 수 있게 저장", "⇧⌘S")
        case .pin: ("화면에 고정", "")
        case .copy: ("복사", "⌘C")
        case .save: ("데스크탑에 저장", "⌘S")
        }
    }
    @ViewBuilder private var tipView: some View {
        GeometryReader { area in
            if let tip, let f = frames[tip] {
                let x: CGFloat = min(max(8, f.midX - tipWidth / 2), area.size.width - tipWidth - 8)
                tipLabel(tip)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tipWidth = $0 }
                    .offset(x: x, y: f.maxY + 13)
                    .transition(.opacity)
            }
        }
        .animation(still ? nil : .snappy(duration: 0.18), value: tip)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func tipLabel(_ tip: Item) -> some View {
        let (plain, key) = Self.label(tip)
        let detail: String = tip == .save ? editor.exporter.summary.map { " · \($0)" } ?? "" : ""
        let shape = RoundedRectangle(cornerRadius: 7)
        return HStack(spacing: 6) {
            Text(plain + detail)
            if !key.isEmpty { Text(key).font(.system(size: 10, weight: .bold)).padding(.horizontal, 5).frame(height: 16).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 4)) }
        }
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).fixedSize()
        .padding(.horizontal, 9).frame(height: 26)
        .background(Color(white: 0.13).opacity(0.97), in: shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    }
}

/// 캔버스 위에 떠 있는 막대.
private struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 12, weight: .semibold)).modifier(FloatingSurface())
    }
}

struct ZoomBar: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    var body: some View {
        HStack(spacing: 0) {
            step("minus", "축소", -1)
            Menu {
                Button("화면에 맞춤  ⌘0") { canvas.zoomToFit() }
                Button("실제 크기  ⌘1") { canvas.zoom(to: 100) }
                Button("200%") { canvas.zoom(to: 200) }
                Button("400%") { canvas.zoom(to: 400) }
            } label: {
                Text("\(editor.zoom)%").monospacedDigit().frame(width: 44, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(BarButtonStyle(fill: 0)).fixedSize()
            .accessibilityLabel("배율 \(editor.zoom)%")
            step("plus", "확대", 1)
        }
        .padding(4).modifier(FloatingBar())
    }
    private func step(_ symbol: String, _ name: String, _ d: Int) -> some View {
        Button { canvas.zoomStep(d) } label: { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).help(d > 0 ? "확대  ⌘+" : "축소  ⌘−").accessibilityLabel(name)
    }
}

/// 옵션 막대는 아래 가운데, 확대 막대는 오른쪽 끝에 둔다. 옵션 막대가 넓어 겹칠 때만 왼쪽으로 비켜 준다.
struct BottomBars: SwiftUI.Layout {
    static let gap: CGFloat = 10
    static func left(_ bar: CGFloat, beside zoom: CGFloat, in width: CGFloat) -> CGFloat {
        let middle = (width - bar) / 2
        return zoom > 0 ? max(gap, min(middle, width - zoom - gap - bar)) : middle
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? sizes.reduce(0) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bar = subviews.first else { return }
        let zoom = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified).width : 0
        bar.place(at: CGPoint(x: b.minX + Self.left(bar.sizeThatFits(.unspecified).width, beside: zoom, in: b.width), y: b.maxY), anchor: .bottomLeading, proposal: .unspecified)
        if subviews.count > 1 { subviews[1].place(at: CGPoint(x: b.maxX, y: b.maxY), anchor: .bottomTrailing, proposal: .unspecified) }
    }
}

/// 고른 표시나 지금 도구에 필요한 것만 보여 주는 막대. 필요한 것이 없으면 사라진다.
struct OptionBar: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    @LocalState private var picking = false
    /// 막대 안은 항상 어둡지만 팝업은 창의 라이트/다크를 따른다.
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    /// 같은 값이면 막대를 다시 만들지 않는다.
    private struct Shape: Hashable { var crop = false, privacy = false, color = false, width = false, fill = false, selected = false, shadow = false, dim = false, strength = false, image = false, many = false, rim = false, lens = false, styles: Tool? }
    private var shape: Shape? {
        if editor.privacy != nil { return Shape(privacy: true) }
        if editor.tool == .crop { return Shape(crop: true) }
        let t = editor.styledTool, many = !editor.group.isEmpty
        if many, t == .select {   // 섞여 있으면 함께 바꿀 수 있는 것만 보인다.
            let kinds = editor.pickedMarks.map(\.tool)
            return Shape(color: kinds.contains(where: \.hasColor), width: kinds.contains(where: Editor.strokes.contains), fill: kinds.allSatisfy(\.canFill),
                         selected: true, shadow: kinds.allSatisfy(\.hasShadow), many: true)
        }
        guard t != .select else { return nil }
        // 이미 칠한 형광펜은 상자와 줄이 서로 바뀔 수 없어 모양을 고르지 않는다.
        let picks = !t.variants.isEmpty && !(t == .highlight && !editor.picked.isEmpty)
        return Shape(color: t.hasColor, width: editor.usesWidth && t != .text, fill: t.canFill, selected: !editor.picked.isEmpty, shadow: t.hasShadow,
                     dim: t == .spotlight && editor.style != Lens.style, strength: t == .pixelate && editor.style != 2, image: t == .image && !many, many: many, rim: t == .counter || t == .text && editor.style == 2, lens: t == .spotlight && editor.style == Lens.style, styles: picks ? t : nil)
    }
    private static let palette: [(String, Color)] = [
        ("빨강", Color(red: 0.95, green: 0.2, blue: 0.2)), ("주황", Color(red: 1, green: 0.55, blue: 0.1)), ("노랑", Color(red: 1, green: 0.84, blue: 0.1)),
        ("초록", Color(red: 0.2, green: 0.75, blue: 0.35)), ("파랑", Color(red: 0.15, green: 0.5, blue: 1)), ("검정", Color(red: 0.1, green: 0.1, blue: 0.11)), ("하양", Color(red: 1, green: 1, blue: 1)),
    ]

    var body: some View {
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
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: shape)
    }
    /// 앞 내용이 먼저 사라진 뒤 새 내용이 나와 겹치지 않게 한다.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.07)), removal: .opacity.animation(.easeOut(duration: 0.07)))
    private func focus() { canvas.window?.makeFirstResponder(canvas) }

    /// 어느 도구든 모양, 색, 효과, 다루기의 차례로 놓는다. 막대가 길어지지 않게 새 기능은 그 칸의 팝업에 넣는다.
    private func style(_ s: Shape) -> some View {
        let form = s.styles != nil || s.fill || s.width || s.strength || s.dim || s.lens || s.image
        return HStack(spacing: 9) {
            if s.many {
                Text("\(editor.group.count)개").monospacedDigit().contentTransition(still ? .identity : .numericText()).padding(.leading, 6).accessibilityLabel("\(editor.group.count)개 선택")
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
                    if s.styles == .arrow { small("arrow.left.arrow.right", "방향 뒤집기") { editor.changeSelected { $0.flip() } } }
                    if s.many { AlignMenu(editor: editor, scheme: scheme) }
                    small("plus.square.on.square", "복제  ⌘D") { editor.duplicateSelected() }
                    small("trash", "삭제  ⌫") { editor.deleteSelected() }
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
        if s.width { width.transition(Self.swap) }
        if s.strength { strength.transition(Self.swap) }
        if s.dim { dim.transition(Self.swap) }
        if s.lens { power.transition(Self.swap) }
        if s.image { ImageOptions(editor: editor).transition(Self.swap) }
    }
    private var strength: some View {
        slide("circle.grid.3x3", "circle.grid.2x2", "세기  [  ]", Binding(get: { editor.strength }, set: { editor.strength = $0 }), 0...1)
    }
    private var dim: some View {
        slide("sun.max", "moon.fill", "바깥 어둡기", Binding(get: { editor.drawing.dim }, set: { v in editor.changeBackdrop { $0.dim = v } }), 0.2...0.9)
    }
    private var power: some View {
        HStack(spacing: 2) {
            slide("minus.magnifyingglass", "plus.magnifyingglass", "배율  [  ]", Binding(get: { editor.power }, set: { editor.setPower($0) }), Lens.powers)
            Text(String(format: "%.1f배", editor.power)).monospacedDigit().frame(width: 40, alignment: .trailing).padding(.trailing, 4).accessibilityHidden(true)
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
            swatch("다른 색…", picked == nil) {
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
    private var width: some View {
        HStack(spacing: 6) {
            // 실제 굵기를 눈으로 가늠할 수 있게 점 크기로 보여 준다.
            Circle().fill(.white).frame(width: editor.thickness + 2, height: editor.thickness + 2).frame(width: 16, height: 20)
            Slider(value: $editor.thickness, in: 2...12).frame(width: 66).controlSize(.small).tint(.white.opacity(0.8))
                .accessibilityLabel(editor.styledTool == .counter ? "크기" : "굵기")
        }.help(editor.styledTool == .counter ? "크기  [  ]" : "굵기  [  ]")
    }
    private var fill: some View {
        HStack(spacing: 2) {
            small("rectangle", "테두리만", on: !editor.filled) { editor.filled = false }
            small("rectangle.fill", "안쪽 채우기", on: editor.filled) { editor.filled = true }
        }.animation(.easeOut(duration: 0.15), value: editor.filled)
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
    @Environment(\.accessibilityReduceMotion) private var still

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

/// 도구 막대의 그림. 스포트라이트는 어두운 화면에 밝은 구멍 하나로, 돋보기를 골라 두었으면 돋보기로 그려 결과가 그대로 보이게 한다.
struct ToolIcon: View {
    let tool: Tool
    var lens = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack { picture.transition(.scale(scale: 0.6).combined(with: .opacity)) }.animation(still ? nil : .snappy(duration: 0.22), value: lens)
    }
    @ViewBuilder private var picture: some View {
        if let symbol = lens ? "plus.magnifyingglass" : tool.symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) } else { Hole().fill(style: FillStyle(eoFill: true)).frame(width: 18, height: 14) }
    }
    private struct Hole: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path(roundedRect: r, cornerRadius: 3.5)
            p.addEllipse(in: CGRect(x: r.midX - 4.25, y: r.midY - 4.25, width: 8.5, height: 8.5))
            return p
        }
    }
}

private struct VariantPicker: View {
    @ObservedObject var editor: Editor
    let tool: Tool
    var body: some View {
        let all = tool.variants
        Segments(count: all.count, selected: all.firstIndex { $0.value == editor.style }, name: { all[$0].name }, pick: { editor.style = all[$0].value }) { i in
            if let symbol = all[i].symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) } else { MarkIcon(mark: Self.sample(tool, all[i].value)) }
        }
    }
    static func sample(_ tool: Tool, _ style: Int) -> Mark {
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        var m = Mark(tool: tool, start: CGPoint(x: 6, y: 6), end: CGPoint(x: 26, y: 22), color: white, width: style == 3 ? 1.9 : 2)
        m.style = style
        switch tool {
        case .arrow: if style == 1 { m.bend = CGPoint(x: 0, y: 0.26) }
        case .text: m.text = "가"; m.width = style == 2 ? 2 : 2.5; m.start = style == 2 ? CGPoint(x: 10.5, y: 9.8) : CGPoint(x: 9, y: 8.8)
        case .counter: m.number = 1; m.width = 2.2; m.start = CGPoint(x: 16, y: 14)
        default: break
        }
        return m
    }
}
/// 서체와 글자 크기. 단추에는 지금 서체로 쓴 Aa와 크기를 보여 준다.
private struct TextPicker: View {
    @ObservedObject var editor: Editor
    let scheme: ColorScheme
    @LocalState private var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Text("Aa").font(.system(size: 13, weight: .bold, design: TextPanel.designs[editor.font]))
                Text("\(editor.textSize)").monospacedDigit().contentTransition(.numericText())
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.6)).rotationEffect(.degrees(open ? 180 : 0))
            }.frame(width: 78, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0.08)).help("서체와 글자 크기  [  ]").accessibilityLabel("\(TextPanel.fonts[editor.font]) 서체, \(editor.textSize) pt")
        .animation(still ? nil : .snappy(duration: 0.2), value: open).animation(still ? nil : .snappy(duration: 0.2), value: editor.textSize)
        .popup($open, .top, editor) { TextPanel(editor: editor) { open = false }.foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}
/// 서체는 견주어 볼 수 있게 골라도 닫지 않고, 크기는 고르면 닫는다.
struct TextPanel: View {
    static let fonts = ["기본", "둥근", "고정폭"], designs: [Font.Design] = [.default, .rounded, .monospaced]
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    var body: some View {
        VStack(spacing: 0) {
            Segments(count: 3, selected: editor.font, tint: .primary, cell: nil, name: { Self.fonts[$0] + " 서체" }, pick: { editor.font = $0 }) { i in
                Text(Self.fonts[i]).font(.system(size: 12, weight: .semibold, design: Self.designs[i]))
            }.frame(width: 204).padding(.top, 12)
            TextSizeList(editor: editor, close: close)
        }
    }
}
/// 흰 테두리와 그림자. 켜 둔 것이 있으면 단추에 파란 점이 붙는다.
private struct EffectsPicker: View {
    @ObservedObject var editor: Editor
    let rim: Bool, shadow: Bool, scheme: ColorScheme
    @LocalState private var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let on = (rim && editor.rim ? ["흰 테두리"] : []) + (shadow && editor.shadow ? ["그림자"] : [])
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .medium))
                    .overlay(alignment: .topTrailing) { Circle().fill(Color.accentColor).overlay(Circle().strokeBorder(.white, lineWidth: 1)).frame(width: 8, height: 8).offset(x: 4, y: -2).scaleEffect(on.isEmpty ? 0.01 : 1).opacity(on.isEmpty ? 0 : 1) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.6)).rotationEffect(.degrees(open ? 180 : 0))
            }.frame(width: 44, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0)).help(on.isEmpty ? "효과" : "효과: " + on.joined(separator: ", ")).accessibilityLabel("효과").accessibilityValue(on.isEmpty ? "없음" : on.joined(separator: ", "))
        .animation(still ? nil : .snappy(duration: 0.2), value: open).animation(still ? nil : .snappy(duration: 0.2), value: on)
        .popup($open, .top, editor) { EffectsPanel(editor: editor, rim: rim, shadow: shadow).foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}
struct EffectsPanel: View {
    @ObservedObject var editor: Editor
    @Environment(\.accessibilityReduceMotion) private var still
    let rim: Bool, shadow: Bool
    var body: some View {
        VStack(spacing: 4) {
            if rim { row("흰 테두리", $editor.rim) { Circle().fill(.secondary).padding(2).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.35), radius: 1) } }
            if shadow { row("그림자", $editor.shadow) { RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.96)).padding(1).shadow(color: .black.opacity(0.55), radius: 2, y: 1.5) } }
        }.padding(8).frame(width: 190)
    }
    /// 줄 어디를 눌러도 켜고 끈다.
    private func row(_ name: String, _ on: Binding<Bool>, @ViewBuilder icon: () -> some View) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 9) {
                icon().frame(width: 18, height: 18)
                Text(name).font(.system(size: 13))
                Spacer(minLength: 0)
                // 시스템 스위치는 팝업이 앞 창이 아니면 켜져 있어도 회색이라 직접 그린다.
                Capsule().fill(on.wrappedValue ? Color.accentColor : .primary.opacity(0.18)).frame(width: 30, height: 18)
                    .overlay(alignment: on.wrappedValue ? .trailing : .leading) { Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1).padding(2) }
                    .animation(still ? nil : .snappy(duration: 0.18), value: on.wrappedValue)
            }.padding(.horizontal, 9).frame(height: 34).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityLabel(name).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
}
struct TextSizeList: View {
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    @LocalState private var typed = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 4), count: 4), spacing: 4) {
                ForEach(Editor.textSizes, id: \.self) { n in
                    let on = n == editor.textSize
                    Button { editor.textSize = n; close() } label: {
                        Text("\(n)").font(.system(size: 13, weight: on ? .bold : .medium)).monospacedDigit().foregroundStyle(on ? .white : .primary)
                            .frame(width: 48, height: 34).background { if on { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor) } }.contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: on ? 0 : 0.06, tint: .primary)).accessibilityLabel("\(n) pt").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 6) {
                Text("직접 입력").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                TextField("크기", text: $typed).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 44).focused($typing)
                    .onSubmit { if let n = Int(typed.trimmingCharacters(in: .whitespaces)) { editor.textSize = n; close() } else { typed = "\(editor.textSize)" } }
                Text("pt").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(width: 204, height: 32)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 1.5).opacity(typing ? 1 : 0))
            .help("8~200 pt")
        }
        .padding(12)
        .onAppear { typed = "\(editor.textSize)"; DispatchQueue.main.async { typing = false } }
        .onChange(of: editor.textSize) { _, n in typed = "\(n)" }
    }
}
/// 실제로 그려질 모양을 작게 보여 준다.
private struct MarkIcon: View {
    let mark: Mark
    var body: some View {
        Canvas { context, size in
            context.withCGContext { ctx in
                ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
                Renderer.paint(mark, in: ctx)
            }
        }.frame(width: 32, height: 28)
    }
}
/// 고른 번호나 다음에 놓을 번호.
private struct NumberStepper: View {
    @ObservedObject var editor: Editor
    let focus: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            step("minus", "번호 줄이기", -1).disabled(editor.shownNumber <= 0)
            TextField("번호", value: Binding(get: { editor.shownNumber }, set: { if $0 != editor.shownNumber { editor.setNumber($0) } }), format: .number.grouping(.never))
                .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden().frame(width: 30, height: 28).onSubmit(focus)
                .accessibilityLabel(editor.selectedMark == nil ? "다음 번호" : "번호")
            step("plus", "번호 늘리기", 1)
        }
        .padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .help(editor.selectedMark == nil ? "다음에 놓을 번호" : "이 표시의 번호")
    }
    private func step(_ symbol: String, _ name: String, _ d: Int) -> some View {
        Button { editor.setNumber(editor.shownNumber + d) } label: { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).frame(width: 22, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).accessibilityLabel(name)
    }
}

/// 넣은 이미지를 골랐을 때: 크기, 붙이는 쪽, 빈 곳 채우기.
private struct ImageOptions: View {
    @ObservedObject var editor: Editor
    private static let sides: [(Side, String)] = [(.left, "rectangle.lefthalf.filled"), (.right, "rectangle.righthalf.filled"), (.top, "rectangle.tophalf.filled"), (.bottom, "rectangle.bottomhalf.filled")]
    var body: some View {
        let r = editor.selectedMark?.rect ?? .zero
        HStack(spacing: 9) {
            Text("\(String(Int(r.width))) × \(String(Int(r.height)))").font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).padding(.leading, 6)
            HStack(spacing: 1) {
                ForEach(Self.sides, id: \.0) { side, symbol in icon(symbol, side.name) { editor.attachSelected(side) } }
            }.padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 2) {
                icon("1.magnifyingglass", "원래 크기로") { editor.resetSelectedSize() }
                icon(editor.drawing.fillsGaps ? "square.dashed.inset.filled" : "square.dashed", editor.drawing.fillsGaps ? "빈 곳을 투명하게" : "빈 곳을 바탕색으로") { editor.fillGaps(!editor.drawing.fillsGaps) }
            }
        }
    }
    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).contentTransition(.symbolEffect(.replace)).frame(width: 32, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).help(name).accessibilityLabel(name)
    }
}

/// 자르는 동안의 막대: 크기, 비율, 마치기.
private struct CropOptions: View {
    @ObservedObject var editor: Editor
    let done: () -> Void, focus: () -> Void

    var body: some View {
        let r = editor.cropShown, changed = r != editor.paper
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                field("너비", Int(r.width)) { editor.sizeCrop(width: $0) }
                Text("×").foregroundStyle(.white.opacity(0.4))
                field("높이", Int(r.height)) { editor.sizeCrop(height: $0) }
            }
            HStack(spacing: 1) {
                ForEach(Editor.cropRatios.indices, id: \.self) { i in
                    let on = editor.cropRatioIndex == i
                    Button { editor.setCropRatio(i); focus() } label: {
                        Text(on && editor.cropTurned && i > 2 ? Editor.cropRatios[i].split(separator: ":").reversed().joined(separator: ":") : Editor.cropRatios[i])
                            .font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(on ? 1 : 0.65))
                            .padding(.horizontal, 7).frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: on ? 0.22 : 0)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .animation(.easeOut(duration: 0.15), value: editor.cropRatioIndex)
            HStack(spacing: 1) {
                icon("rectangle.portrait.rotate", "가로세로 바꾸기") { editor.turnCrop() }.disabled(editor.cropRatioIndex == 2)
                icon("arrow.counterclockwise", "자르기 전으로") { editor.resetCrop() }.disabled(!changed)
            }
            HStack(spacing: 4) {
                Button { editor.cancelCrop(); focus() } label: { Text("취소").padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0.1)).help("취소  Esc")
                Button(action: done) {
                    Text("자르기").padding(.horizontal, 11).frame(height: 30).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0)).help("자르기  ↩")
            }
        }
    }
    private func field(_ name: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField(name, value: Binding(get: { value }, set: { if $0 != value { set($0) } }), format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden()
            .frame(width: 46, height: 28).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit(focus).accessibilityLabel(name)
    }
    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button { action(); focus() } label: { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).help(name).accessibilityLabel(name)
    }
}
