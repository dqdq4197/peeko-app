import AppKit
import SwiftUI

/// 위에는 도구, 아래에는 지금 도구에 필요한 옵션만 띄운다.
struct EditorView: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    let copy: () -> Void, save: () -> Void, pin: () -> Void, saveProject: () -> Void
    var saveAs: () -> Void = {}, printOut: () -> Void = {}, openExport: () -> Void = {}
    var room: PanelRoom?
    @ObservedObject var bar = TitleBar()
    var sharer: Sharer?
    @LocalState private var exporting = false
    @LocalState private var sharing = false

    enum Item: Hashable { case tool(Tool), privacy, insert, export, backdrop, undo, redo, share, pin, copy, save, tone }
    @Still private var still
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
                        .overlay(alignment: .top) { if editor.comparing { Text("원본").padding(.horizontal, 12).frame(height: 28).modifier(FloatingBar()).padding(.top, 14).transition(.opacity).allowsHitTesting(false) } }
                        .animation(.easeOut(duration: 0.12), value: editor.comparing)
                    GlassGroup { BottomBars {
                    OptionBar(editor: editor, canvas: canvas).padding(.bottom, 16)
                    // 패널이 열려 좁을 때 표시를 고르면 옵션 막대에 자리를 내준다.
                    if !(editor.showsPanel && !editor.picked.isEmpty) {
                        ZoomBar(editor: editor, canvas: canvas).padding(.trailing, 16).padding(.bottom, 20).transition(.opacity)
                    }
                    } }
                }
                if editor.showsPanel {
                    // 두 패널은 같은 자리에서 내용만 바뀐다.
                    Group {
                        if editor.showsTone { TonePanel(editor: editor, close: closePanel, needs: { if editor.showsTone { room?.fit(content: $0 + 47) } }) } else {
                            BackdropPanel(editor: editor, presets: editor.presets, close: closePanel, needs: { if editor.showsBackdrop { room?.fit(content: $0 + 47) } })
                        }
                    }.transition(still ? .opacity : .move(edge: .trailing))
                }
            }
            .clipped()
            .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.3), value: editor.showsPanel)
            .animation(.easeOut(duration: 0.15), value: editor.picked.isEmpty)
            .onChange(of: editor.showsPanel) { _, on in if !on { room?.restore() } }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background { Desks.Place(desk: desk).frame(width: 0, height: 0) }
        .overlay(alignment: .topLeading) { tipView }
        .coordinateSpace(.named("editor"))
        .task(id: hovered) {
            // 처음에는 잠깐 기다렸다가 보이고, 보이는 동안에는 옆 버튼으로 바로 옮겨 간다.
            try? await Moment.wait(Double(hovered == nil ? 120 : tip == nil ? 450 : 0) / 1000)
            if !Task.isCancelled { tip = hovered }
        }
    }

    private func closePanel() { editor.closePanel(); canvas.window?.makeFirstResponder(canvas) }

    // MARK: 도구 막대

    private static let groups: [[Tool]] = [[.select], [.arrow, .line, .pen, .rect, .ellipse], [.text, .counter, .highlight], [.pixelate, .spotlight]]

    private var toolbar: some View {
        BarRow(gap: 10) {
            HStack(spacing: 2) {
                button(.undo, "arrow.uturn.backward") { editor.undo() }.disabled(!editor.canUndo)
                button(.redo, "arrow.uturn.forward") { editor.redo() }.disabled(!editor.canRedo)
            }
            HStack(spacing: 6) {
                ForEach(Self.groups, id: \.self) { group in cluster {
                    ForEach(group, id: \.self, content: toolButton)
                    if group.contains(.pixelate) { button(.privacy, "eye.slash", on: editor.privacy != nil) { canvas.togglePrivacy() } }
                } }
                cluster {
                    toolButton(.crop)
                    button(.insert, "photo.badge.plus") { canvas.chooseImages() }
                    button(.tone, "slider.horizontal.3", on: editor.showsTone || !editor.drawing.tone.plain) { canvas.commitText(); editor.toggleTone() }
                    button(.backdrop, "photo.artframe", on: editor.showsBackdrop || editor.drawing.backdrop != nil) { canvas.commitText(); editor.toggleBackdrop() }
                }
            }
            HStack(spacing: 2) {
                button(.share, "square.and.arrow.up", on: sharing) { hovered = nil; openExport(); sharing = true }
                    .background { if let sharer { AnchorView(view: sharer.anchor) } }
                    .popup($sharing, .bottom, editor) {
                        if let sharer { SharePanel(exporter: editor.exporter, sharer: sharer, saveWork: { sharing = false; saveProject() }) { sharing = false }.onDisappear { sharer.cancel(); finish() } }
                    }
                button(.pin, "pin", action: pin)
                button(.copy, "doc.on.doc", action: copy)
                HStack(spacing: 0) {
                    Button(action: save) {
                        Text("저장").font(.system(size: 12.5, weight: .semibold)).fixedSize().padding(.leading, 13).padding(.trailing, 9).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(BarButtonStyle(fill: 0) { hover(.save, $0) })
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[.save] = $0 }
                    Capsule().fill(.white.opacity(0.3)).frame(width: 1, height: 14)
                    Button { tip = nil; hovered = nil; openExport(); exporting = true } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).rotationEffect(.degrees(exporting ? 180 : 0)).frame(width: 23, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(BarButtonStyle(fill: 0) { hover(.export, $0) }).accessibilityLabel("형식과 크기")
                    .animation(still ? nil : .snappy(duration: 0.22), value: exporting)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frames[.export] = $0 }
                    .popup($exporting, .bottom, editor) {
                        ExportPanel(exporter: editor.exporter, save: { exporting = false; save() }, saveAs: { exporting = false; saveAs() }, saveProject: { exporting = false; saveProject() })
                            .onDisappear(perform: finish)
                    }
                }
                .foregroundStyle(.white).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 6)
            }
        }
        .padding(.leading, bar.leading).padding(.trailing, 12).frame(height: TitleBar.height)
        .background(WindowDragArea())
        // 단추는 저장 팝업 안에 있지만 단축키는 언제나 듣는다.
        .onAppear { canvas.saveProject = saveProject; canvas.copyAll = copy }
        .animation(still ? nil : .snappy(duration: 0.25), value: bar.leading)
    }
    /// 저장과 공유 가운데 하나를 닫고 바로 다른 것을 열었으면 만들던 결과를 버리지 않는다.
    private func finish() { if !exporting, !sharing { editor.exporter.close() } }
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
        case .tool(.spotlight): (L("스포트라이트 · 돋보기"), Tool.spotlight.key.name)   // 돋보기가 이 안에 있음을 알린다.
        case .tool(.text): (L("텍스트 · 글자 고치기"), Tool.text.key.name)
        case .tool(.pen): (L("펜 · 멈추면 반듯하게"), Tool.pen.key.name)
        case .tool(let t): (t.title, t.key.name)
        case .privacy: (L("개인정보 찾기"), "⇧M")
        case .insert: (Tool.image.title, Tool.image.key.name)
        case .export: (L("형식과 크기"), "")
        case .tone: (L("보정"), "E")
        case .backdrop: (L("배경"), "B")
        case .undo: (L("실행 취소"), "⌘Z")
        case .redo: (L("다시 실행"), "⇧⌘Z")
        case .share: (L("공유"), "")
        case .pin: (L("화면에 고정"), "")
        case .copy: (L("복사"), "⌘C")
        case .save: (L("\(Library.shelfName)에 저장"), "⌘S")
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
        let detail: String = tip == .save ? editor.exporter.summary.map { " · \($0)" } ?? "" : tip == .copy && !editor.picked.isEmpty ? L(" · 고른 표시도 함께") : ""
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

/// 왼쪽 끝, 가운데, 오른쪽 끝에 놓는 한 줄. 좁아서 한가운데 둘 수 없으면 가운데 것이 비켜서고, 셋 모두 제 폭을 지킨다.
/// 양쪽에 같은 폭을 주면 한쪽은 자리가 남는데도 다른 쪽의 글자가 잘린다.
struct BarRow: SwiftUI.Layout {
    let gap: CGFloat
    /// 가운데 것의 왼쪽 끝.
    static func middle(_ width: CGFloat, _ l: CGFloat, _ m: CGFloat, _ r: CGFloat, _ gap: CGFloat) -> CGFloat { max(l + gap, min((width - m) / 2, width - r - gap - m)) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = subviews.map { $0.sizeThatFits(.unspecified) }, least = all.reduce(0) { $0 + $1.width } + gap * CGFloat(max(0, all.count - 1))
        return CGSize(width: max(least, proposal.replacingUnspecifiedDimensions(by: CGSize(width: least, height: 0)).width), height: all.map(\.height).max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let w = subviews.map { $0.sizeThatFits(.unspecified).width }, x = [0, Self.middle(b.width, w[0], w[1], w[2], gap), b.width - w[2]]
        for i in 0..<3 { subviews[i].place(at: CGPoint(x: b.minX + x[i], y: b.midY), anchor: .leading, proposal: .unspecified) }
    }
}

/// 캔버스 위에 떠 있는 막대.
struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 12, weight: .semibold)).modifier(FloatingSurface())
    }
}

struct ZoomBar: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    var body: some View {
        HStack(spacing: 0) {
            step("minus", L("축소"), -1)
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
            step("plus", L("확대"), 1)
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
