import AppKit
import SwiftUI

@MainActor
final class Editor: ObservableObject {
    let renderer: Renderer
    let scale: CGFloat
    @Published var drawing = Drawing()
    @Published var tool: Tool = .arrow
    @Published var color = Color(red: 0.95, green: 0.2, blue: 0.2) { didSet { restyle { $0.color = markColor } } }
    @Published var thickness: CGFloat = 4 { didSet { restyle { $0.width = markWidth } } }
    @Published var filled = false { didSet { restyle { if $0.canFill { $0.filled = filled } } } }
    /// 표시를 고르면 도구 막대도 그 표시의 색과 굵기로 바뀐다.
    @Published var selected: UUID? { didSet { syncStyle() } }
    private var syncing = false
    private var lastTouch: (id: UUID, time: Date)?
    private var undoStack: [Drawing] = []
    private var redoStack: [Drawing] = []

    init(image: CGImage, scale: CGFloat) { renderer = Renderer(image); self.scale = scale }

    var markWidth: CGFloat { thickness * scale }
    var markColor: CGColor { NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1) }
    var selectedMark: Mark? { drawing.marks.first { $0.id == selected } }
    var showsFill: Bool { selectedMark?.canFill ?? (tool == .rect || tool == .ellipse) }

    private func syncStyle() {
        guard let m = selectedMark else { return }
        syncing = true
        defer { syncing = false }
        color = Color(cgColor: m.color)
        thickness = m.width / scale
        if m.canFill { filled = m.filled }
    }
    /// 고른 표시를 바꾼다. 슬라이더처럼 이어지는 조작은 실행 취소 한 번으로 묶는다.
    func changeSelected(_ change: (inout Mark) -> Void) {
        guard let i = drawing.marks.firstIndex(where: { $0.id == selected }) else { return }
        var m = drawing.marks[i]
        change(&m)
        guard m != drawing.marks[i] else { return }
        if lastTouch?.id != m.id || Date().timeIntervalSince(lastTouch!.time) > 0.8 { checkpoint() }
        lastTouch = (m.id, Date())
        drawing.marks[i] = m
    }
    private static let backdropTouch = UUID()
    /// 배경 설정을 바꾼다. 슬라이더를 끄는 동안의 변화는 한 번에 취소된다.
    func changeBackdrop(_ change: (inout Drawing) -> Void) {
        var d = drawing
        change(&d)
        guard d != drawing else { return }
        if lastTouch?.id != Self.backdropTouch || Date().timeIntervalSince(lastTouch!.time) > 0.8 { checkpoint() }
        lastTouch = (Self.backdropTouch, Date())
        drawing = d
    }
    private func restyle(_ change: (inout Mark) -> Void) { if !syncing { changeSelected(change) } }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var nextNumber: Int { (drawing.marks.map(\.number).max() ?? 0) + 1 }

    func checkpoint() { undoStack.append(drawing); redoStack = []; lastTouch = nil }
    func dropCheckpointIfUnchanged() { if undoStack.last == drawing { undoStack.removeLast() } }
    func undo() { if let d = undoStack.popLast() { redoStack.append(drawing); drawing = d; selected = nil } }
    func redo() { if let d = redoStack.popLast() { undoStack.append(drawing); drawing = d; selected = nil } }
    func deleteSelected() {
        guard let id = selected else { return }
        checkpoint()
        drawing.marks.removeAll { $0.id == id }
        selected = nil
    }
}

@MainActor
final class AnnotateWindow: NSObject, NSWindowDelegate {
    private static var open: Set<AnnotateWindow> = []
    private let window: NSWindow
    private let editor: Editor
    private let canvas: CanvasView
    private var saved: Drawing
    private lazy var original = Project.png(editor.renderer.base)

    @discardableResult
    static func open(_ url: URL) -> Bool {
        // 전에 편집해서 저장한 것이면 표시를 고칠 수 있는 상태로 연다.
        let side = Project.sidecar(for: url).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        if let file = url.pathExtension == "softshot" ? url : side {
            do {
                let p = try Project.load(file)
                open.insert(AnnotateWindow(image: p.image, scale: p.scale, title: url.lastPathComponent, drawing: p.drawing))
                return true
            } catch where side == nil {
                HUD.show("프로젝트를 열 수 없습니다: \((error as? CaptureError)?.localizedDescription ?? "Softshot 파일이 아니거나 손상되었습니다")")
                return false
            } catch { HUD.show("편집 정보를 읽지 못해 이미지만 엽니다") }
        }
        guard let (image, scale) = Library.loadImage(url) else { HUD.show("이미지를 열 수 없습니다"); return false }
        open.insert(AnnotateWindow(image: image, scale: scale, title: url.lastPathComponent))
        return true
    }

    private init(image: CGImage, scale: CGFloat, title: String, drawing: Drawing = Drawing()) {
        editor = Editor(image: image, scale: scale)
        editor.drawing = drawing
        saved = drawing
        if !drawing.marks.isEmpty { editor.tool = .select }
        canvas = CanvasView(editor: editor)
        let visible = NSScreen.main!.visibleFrame
        let w = min(visible.width * 0.85, max(920, CGFloat(image.width) / scale + 60))
        let h = min(visible.height * 0.85, max(480, CGFloat(image.height) / scale + 120))
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: 920, height: 400)
        window.contentView = NSHostingView(rootView: EditorView(
            editor: editor, canvas: canvas,
            copy: { [weak self] in self?.copy() }, save: { [weak self] in self?.save() },
            pin: { [weak self] in self?.pin() }, saveProject: { [weak self] in self?.saveProject() }))
        window.center()
        AppWindows.present(window)
        window.makeFirstResponder(canvas)
    }

    private func export() -> URL? {
        canvas.commitText()
        guard let image = editor.renderer.export(editor.drawing) else { HUD.show("내보내기에 실패했습니다"); return nil }
        let url = Library.newURL("png")
        do { try Library.writePNG(image, to: url, scale: editor.scale) }
        catch { HUD.show(error.localizedDescription); return nil }
        saved = editor.drawing
        if editor.drawing != Drawing(), let side = Project.sidecar(for: url), let png = original {
            do { try Project(scale: editor.scale, png: png, drawing: editor.drawing).write(to: side) }
            catch { NSLog("편집 정보를 저장하지 못했습니다: %@", error.localizedDescription) }
        }
        return url
    }
    private func saveProject() {
        canvas.commitText()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Project.type]
        panel.nameFieldStringValue = (window.title as NSString).deletingPathExtension + ".softshot"
        panel.message = "모자이크나 자르기로 가린 부분도 원본 그대로 들어갑니다. 다른 사람에게는 PNG로 보내세요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = original else { throw CaptureError("원본 이미지를 담지 못했습니다.") }
            try Project(scale: editor.scale, png: png, drawing: editor.drawing).write(to: url)
            saved = editor.drawing
            HUD.show("프로젝트를 저장했습니다")
        } catch { HUD.show("프로젝트 저장 실패: \(error.localizedDescription)") }
    }
    private func copy() { if let u = export() { Library.copyToPasteboard(u); HUD.show("복사했습니다") } }
    private func save() {
        guard let u = export() else { return }
        do { _ = try Library.saveToDesktop(u); HUD.show("데스크탑에 저장했습니다") }
        catch { HUD.show(error.localizedDescription) }
    }
    private func pin() { if let u = export() { PinWindow.show(u) } }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard editor.drawing != saved else { return true }
        let alert = NSAlert()
        alert.messageText = "편집한 내용을 저장할까요?"
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "저장 안 함")
        switch alert.runModal() {
        case .alertFirstButtonReturn: save(); return editor.drawing == saved
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func windowWillClose(_ notification: Notification) {
        Self.open.remove(self)
        AppWindows.closed(window)
    }
}

private struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ view: CanvasView, context: Context) { view.needsDisplay = true }
}

struct BackdropPanel: View {
    @ObservedObject var editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                swatch("없음", nil) { Image(systemName: "nosign").foregroundStyle(.secondary) }
                ForEach(Drawing.backdrops.indices, id: \.self) { i in
                    swatch(Drawing.backdrops[i].0, i) {
                        LinearGradient(colors: Drawing.backdrops[i].1.map { Color(cgColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                swatch("단색", Drawing.solid) { solid }
            }
            HStack {
                Text("단색")
                Spacer()
                ColorPicker("단색 고르기", selection: Binding(get: { solid }, set: { c in
                    guard let v = NSColor(c).usingColorSpace(.sRGB) else { return }
                    editor.changeBackdrop { $0.solidColor = [v.redComponent, v.greenComponent, v.blueComponent, 1]; $0.backdrop = Drawing.solid }
                }), supportsOpacity: false).labelsHidden()
            }
            Group {
                slider("여백", \.padding, 0...0.3)
                slider("모서리", \.corner, 0...0.12)
                slider("그림자", \.shadow, 0...0.9)
            }.disabled(editor.drawing.backdrop == nil)
        }
        .padding(16).frame(width: 300)
    }
    private var solid: Color {
        let c = editor.drawing.solidColor
        return Color(red: c[0], green: c[1], blue: c[2])
    }
    private func slider(_ name: String, _ key: WritableKeyPath<Drawing, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack {
            Text(name).frame(width: 48, alignment: .leading)
            Slider(value: Binding(get: { editor.drawing[keyPath: key] }, set: { v in editor.changeBackdrop { $0[keyPath: key] = v } }), in: range)
                .accessibilityLabel(name)
        }
    }
    private func swatch(_ name: String, _ value: Int?, @ViewBuilder _ fill: () -> some View) -> some View {
        let on = editor.drawing.backdrop == value
        return Button { editor.changeBackdrop { $0.backdrop = value } } label: {
            ZStack { Color.gray.opacity(0.15); fill() }
                .frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : .gray.opacity(0.35), lineWidth: on ? 3 : 1))
        }.buttonStyle(.plain).help(name).accessibilityLabel("배경 \(name)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct EditorView: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    let copy: () -> Void, save: () -> Void, pin: () -> Void, saveProject: () -> Void
    @State private var showsBackdrop = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(Tool.allCases, id: \.self) { tool in
                    Button { canvas.commitText(); editor.tool = tool; editor.selected = nil } label: {
                        Image(systemName: tool.symbol).frame(width: 28, height: 26)
                            .background(editor.tool == tool ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(editor.tool == tool ? .white : .primary)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(tool.title).accessibilityLabel(tool.title)
                }
                Divider().frame(height: 20).padding(.horizontal, 4)
                ColorPicker("", selection: $editor.color, supportsOpacity: false).labelsHidden()
                Slider(value: $editor.thickness, in: 2...12).frame(width: 80).help("굵기").accessibilityLabel("굵기")
                Toggle(isOn: $editor.filled) { Image(systemName: editor.filled ? "square.fill" : "square") }
                    .toggleStyle(.button).disabled(!editor.showsFill).help("도형 안쪽 채우기").accessibilityLabel("도형 안쪽 채우기")
                Button("배경") { showsBackdrop.toggle() }
                    .popover(isPresented: $showsBackdrop, arrowEdge: .bottom) { BackdropPanel(editor: editor) }
                Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z").disabled(!editor.canUndo).help("실행 취소")
                Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo).help("다시 실행")
                Spacer(minLength: 8)
                Button(action: saveProject) { Image(systemName: "square.and.arrow.down.on.square") }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .help("다시 편집할 수 있는 프로젝트로 저장").accessibilityLabel("프로젝트로 저장")
                Button("고정", action: pin)
                Button("복사", action: copy).keyboardShortcut("c")
                Button("저장", action: save).keyboardShortcut("s").buttonStyle(.borderedProminent)
            }.padding(8)
            Divider()
            CanvasHost(canvas: canvas, editor: editor)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

@MainActor
final class CanvasView: NSView, NSTextFieldDelegate {
    private let editor: Editor
    private var draft: Mark?
    private var lastPoint: CGPoint?
    private(set) var field: NSTextField?
    private var textOrigin = CGPoint.zero
    private var editing: UUID?
    private var grabbed: Int?
    /// 옮기기 시작할 때의 표시. 붙었다가도 다시 떨어질 수 있도록 항상 여기서부터 계산한다.
    private var moving: Mark?
    private(set) var guides = Snap.Guides()

    init(editor: Editor) { self.editor = editor; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var visibleDrawing: Drawing {
        var d = editor.drawing
        if editor.tool == .crop { d.crop = nil; d.backdrop = nil }
        return d
    }
    /// 이미지 좌표 → 뷰 좌표
    var transform: CGAffineTransform {
        let out = editor.renderer.outputRect(visibleDrawing)
        let area = bounds.insetBy(dx: 20, dy: 20)
        let k = max(0.01, min(area.width / out.width, area.height / out.height, 1 / editor.scale * 2))
        return CGAffineTransform(translationX: bounds.midX - out.midX * k, y: bounds.midY - out.midY * k).scaledBy(x: k, y: k)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        ctx.saveGState()
        ctx.concatenate(transform)
        var d = visibleDrawing
        if let draft, draft.tool != .crop { d.marks.append(draft) }
        if let editing { d.marks.removeAll { $0.id == editing } }
        editor.renderer.draw(d, in: ctx)
        let k = transform.a
        if editor.tool == .crop {
            let crop = draft?.rect ?? editor.drawing.crop ?? editor.renderer.full
            ctx.addRect(editor.renderer.full); ctx.addRect(crop)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5)); ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(2 / k); ctx.stroke(crop)
        }
        if guides != Snap.Guides() {
            let out = editor.renderer.outputRect(visibleDrawing)
            ctx.setStrokeColor(NSColor.systemPink.cgColor); ctx.setLineWidth(1 / k)
            if let x = guides.x { ctx.move(to: CGPoint(x: x, y: out.minY)); ctx.addLine(to: CGPoint(x: x, y: out.maxY)) }
            if let y = guides.y { ctx.move(to: CGPoint(x: out.minX, y: y)); ctx.addLine(to: CGPoint(x: out.maxX, y: y)) }
            ctx.strokePath()
        }
        if let m = editor.drawing.marks.first(where: { $0.id == editor.selected }) {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5 / k); ctx.setLineDash(phase: 0, lengths: [5 / k, 4 / k])
            if !m.isLine { ctx.stroke(m.bounds.insetBy(dx: -4 / k, dy: -4 / k)) }
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for h in m.handles {
                let dot = CGRect(x: h.x - 5 / k, y: h.y - 5 / k, width: 10 / k, height: 10 / k)
                ctx.fillEllipse(in: dot); ctx.strokeEllipse(in: dot)
            }
        }
        ctx.restoreGState()
    }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(transform.inverted())
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        commitText()
        let p = point(event), color = editor.markColor
        lastPoint = p
        switch editor.tool {
        case .select:
            let reach = 9 / transform.a
            grabbed = editor.selectedMark?.handles.firstIndex { hypot($0.x - p.x, $0.y - p.y) < reach }
            if let i = grabbed, let m = editor.selectedMark {
                editor.checkpoint()
                let fixed = m.anchor(for: i), moving = m.handles[i]
                // 항상 end가 움직이는 쪽이 되게 한다. 화살표는 방향이 뒤집히지 않도록 그대로 둔다.
                if !m.isLine { update(m.id) { $0.start = fixed; $0.end = moving } }
                return
            }
            editor.selected = editor.drawing.marks.last { $0.hit(p) }?.id
            if event.clickCount == 2, let m = editor.selectedMark, m.tool == .text { beginText(at: m.start, editing: m); return }
            moving = editor.selectedMark
            editor.checkpoint()
        case .text:
            beginText(at: p)
        case .counter:
            editor.checkpoint()
            editor.drawing.marks.append(Mark(tool: .counter, start: p, end: p, color: color,
                                             width: editor.markWidth, number: editor.nextNumber))
        default:
            draft = Mark(tool: editor.tool, start: p, end: p, color: color, width: editor.markWidth,
                         filled: editor.filled && editor.showsFill, points: editor.tool == .pen ? [p] : [])
        }
    }

    private func update(_ id: UUID?, _ change: (inout Mark) -> Void) {
        if let i = editor.drawing.marks.firstIndex(where: { $0.id == id }) { change(&editor.drawing.marks[i]) }
    }
    /// Shift: 선은 45도 단위, 상자는 정사각형.
    private func constrain(_ p: CGPoint, from s: CGPoint, line: Bool) -> CGPoint {
        if line {
            let len = hypot(p.x - s.x, p.y - s.y), a = (atan2(p.y - s.y, p.x - s.x) / (.pi / 4)).rounded() * .pi / 4
            return CGPoint(x: s.x + cos(a) * len, y: s.y + sin(a) * len)
        }
        let side = max(abs(p.x - s.x), abs(p.y - s.y))
        return CGPoint(x: s.x + (p.x < s.x ? -side : side), y: s.y + (p.y < s.y ? -side : side))
    }

    private func snap(without id: UUID?) -> Snap {
        let base = editor.tool == .crop ? editor.renderer.full : editor.renderer.contentRect(editor.drawing)
        let others = editor.tool == .crop ? [] : editor.drawing.marks.filter { $0.id != id }.map(\.snapRect)
        return Snap(to: [base] + others, reach: 6 / transform.a)
    }

    override func mouseDragged(with event: NSEvent) {
        var p = point(event)
        guides = Snap.Guides()
        // ⌘를 누르고 있으면 붙지 않는다.
        let snaps = !event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        if editor.tool == .select, let i = grabbed, let m = editor.selectedMark {
            let fixed = m.isLine ? m.anchor(for: i) : m.start
            if shift { p = constrain(p, from: fixed, line: m.isLine) } else if snaps { (p, guides) = snap(without: m.id).point(p) }
            update(m.id) { if m.isLine, i == 0 { $0.start = p } else { $0.end = p } }
        } else if editor.tool == .select, let from = lastPoint, var m = moving {
            m.offset(p.x - from.x, p.y - from.y)
            if snaps {
                let s = snap(without: m.id).move(m.snapRect)
                m.offset(s.dx, s.dy)
                guides = s.guides
            }
            update(m.id) { $0 = m }
        } else if let d = draft {
            if d.tool == .pen {
                if let q = d.points.last, hypot(p.x - q.x, p.y - q.y) >= 2 { draft?.points.append(p) }
            } else if shift { p = constrain(p, from: d.start, line: d.isLine) } else if snaps { (p, guides) = snap(without: nil).point(p) }
            draft?.end = p
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guides = Snap.Guides()
        needsDisplay = true
        if editor.tool == .select { editor.dropCheckpointIfUnchanged(); grabbed = nil; moving = nil }
        guard let m = draft else { return }
        draft = nil
        needsDisplay = true
        guard m.tool == .pen ? m.points.count > 2 : hypot(m.end.x - m.start.x, m.end.y - m.start.y) > 4 else { return }
        editor.checkpoint()
        if m.tool == .crop {
            let r = m.rect.intersection(editor.renderer.full)
            // integral은 미세한 좌표 오차에도 1픽셀 커지므로 가장 가까운 화소 경계로 맞춘다.
            let x0 = r.minX.rounded(), y0 = r.minY.rounded()
            let crop = r.isNull ? .zero : CGRect(x: x0, y: y0, width: r.maxX.rounded() - x0, height: r.maxY.rounded() - y0)
            if crop.width > 4, crop.height > 4 { editor.drawing.crop = crop }
            editor.tool = .select
        } else {
            editor.drawing.marks.append(m)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: editor.deleteSelected()
        case 53: editor.selected = nil
        case 123...126:
            let n: CGFloat = (event.modifierFlags.contains(.shift) ? 10 : 1) * editor.scale
            editor.changeSelected { $0.offset(event.keyCode == 123 ? -n : event.keyCode == 124 ? n : 0, event.keyCode == 125 ? -n : event.keyCode == 126 ? n : 0) }
        default: super.keyDown(with: event)
        }
    }

    // MARK: 텍스트 입력

    /// 이미 있는 텍스트를 주면 그 글을 고친다.
    private func beginText(at p: CGPoint, editing m: Mark? = nil) {
        textOrigin = p
        editing = m?.id
        needsDisplay = true
        let k = transform.a, size = (m?.fontSize ?? editor.markWidth * 6) * k, v = p.applying(transform)
        let f = NSTextField(frame: CGRect(x: v.x - 2, y: v.y - size * 0.35, width: max(200, bounds.maxX - v.x - 10), height: size * 1.5))
        f.font = .boldSystemFont(ofSize: size)
        f.textColor = NSColor(editor.color)
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.placeholderString = "텍스트"
        f.stringValue = m?.text ?? ""
        f.delegate = self
        f.target = self; f.action = #selector(textEntered)
        addSubview(f)
        field = f
        window?.makeFirstResponder(f)
    }
    @objc private func textEntered() { commitText() }

    func commitText() {
        guard let f = field else { return }
        field = nil
        let text = f.stringValue
        f.removeFromSuperview()
        needsDisplay = true
        if let id = editing {
            editing = nil
            guard let old = editor.drawing.marks.first(where: { $0.id == id }), old.text != text else { return }
            editor.checkpoint()
            if text.trimmingCharacters(in: .whitespaces).isEmpty { editor.drawing.marks.removeAll { $0.id == id } } else { update(id) { $0.text = text } }
            return
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        editor.checkpoint()
        editor.drawing.marks.append(Mark(tool: .text, start: textOrigin, end: textOrigin,
            color: editor.markColor, width: editor.markWidth, text: text))
    }
}
