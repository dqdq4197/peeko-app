import AppKit
import SwiftUI

@MainActor
final class Editor: ObservableObject {
    let renderer: Renderer
    let scale: CGFloat
    @Published var drawing = Drawing()
    @Published var tool: Tool = .arrow
    @Published var color = Color(red: 0.95, green: 0.2, blue: 0.2)
    @Published var thickness: CGFloat = 4
    @Published var selected: UUID?
    private var undoStack: [Drawing] = []
    private var redoStack: [Drawing] = []

    init(image: CGImage, scale: CGFloat) { renderer = Renderer(image); self.scale = scale }

    var markWidth: CGFloat { thickness * scale }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var nextNumber: Int { (drawing.marks.map(\.number).max() ?? 0) + 1 }

    func checkpoint() { undoStack.append(drawing); redoStack = [] }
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
    private var saved = Drawing()

    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let (image, scale) = Library.loadImage(url) else { HUD.show("이미지를 열 수 없습니다"); return false }
        open.insert(AnnotateWindow(image: image, scale: scale, title: url.lastPathComponent))
        return true
    }

    private init(image: CGImage, scale: CGFloat, title: String) {
        editor = Editor(image: image, scale: scale)
        canvas = CanvasView(editor: editor)
        let visible = NSScreen.main!.visibleFrame
        let w = min(visible.width * 0.85, max(860, CGFloat(image.width) / scale + 60))
        let h = min(visible.height * 0.85, max(480, CGFloat(image.height) / scale + 120))
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: 860, height: 400)
        window.contentView = NSHostingView(rootView: EditorView(
            editor: editor, canvas: canvas,
            copy: { [weak self] in self?.copy() }, save: { [weak self] in self?.save() },
            pin: { [weak self] in self?.pin() }))
        window.center()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    private func export() -> URL? {
        canvas.commitText()
        guard let image = editor.renderer.export(editor.drawing) else { HUD.show("내보내기에 실패했습니다"); return nil }
        let url = Library.newURL("png")
        do { try Library.writePNG(image, to: url, scale: editor.scale) }
        catch { HUD.show(error.localizedDescription); return nil }
        saved = editor.drawing
        return url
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
        if Self.open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

private struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ view: CanvasView, context: Context) { view.needsDisplay = true }
}

struct EditorView: View {
    @ObservedObject var editor: Editor
    let canvas: CanvasView
    let copy: () -> Void, save: () -> Void, pin: () -> Void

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
                Slider(value: $editor.thickness, in: 2...12).frame(width: 80).help("굵기")
                Picker("", selection: Binding(get: { editor.drawing.backdrop ?? -1 }, set: { v in
                    editor.checkpoint(); editor.drawing.backdrop = v < 0 ? nil : v })) {
                    Text("배경 없음").tag(-1)
                    ForEach(Drawing.backdrops.indices, id: \.self) { Text(Drawing.backdrops[$0].0).tag($0) }
                }.labelsHidden().frame(width: 100)
                Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z").disabled(!editor.canUndo).help("실행 취소")
                Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo).help("다시 실행")
                Spacer(minLength: 8)
                Button("고정", action: pin)
                Button("복사", action: copy).keyboardShortcut("c")
                Button("저장", action: save).keyboardShortcut("s").buttonStyle(.borderedProminent)
            }.padding(8)
            Divider()
            CanvasHost(canvas: canvas, editor: editor)
        }
    }
}

@MainActor
final class CanvasView: NSView, NSTextFieldDelegate {
    private let editor: Editor
    private var draft: Mark?
    private var lastPoint: CGPoint?
    private(set) var field: NSTextField?
    private var textOrigin = CGPoint.zero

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
        editor.renderer.draw(d, in: ctx)
        let k = transform.a
        if editor.tool == .crop {
            let crop = draft?.rect ?? editor.drawing.crop ?? editor.renderer.full
            ctx.addRect(editor.renderer.full); ctx.addRect(crop)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5)); ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(2 / k); ctx.stroke(crop)
        }
        if let m = editor.drawing.marks.first(where: { $0.id == editor.selected }) {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5 / k); ctx.setLineDash(phase: 0, lengths: [5 / k, 4 / k])
            ctx.stroke(m.bounds.insetBy(dx: -4 / k, dy: -4 / k))
        }
        ctx.restoreGState()
    }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(transform.inverted())
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        commitText()
        let p = point(event), color = NSColor(editor.color).usingColorSpace(.sRGB)!.cgColor
        lastPoint = p
        switch editor.tool {
        case .select:
            editor.selected = editor.drawing.marks.last { $0.hit(p) }?.id
            editor.checkpoint()
        case .text:
            beginText(at: p)
        case .counter:
            editor.checkpoint()
            editor.drawing.marks.append(Mark(tool: .counter, start: p, end: p, color: color,
                                             width: editor.markWidth, number: editor.nextNumber))
        default:
            draft = Mark(tool: editor.tool, start: p, end: p, color: color, width: editor.markWidth)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        var p = point(event)
        if editor.tool == .select, let last = lastPoint,
           let i = editor.drawing.marks.firstIndex(where: { $0.id == editor.selected }) {
            let dx = p.x - last.x, dy = p.y - last.y
            editor.drawing.marks[i].start.x += dx; editor.drawing.marks[i].start.y += dy
            editor.drawing.marks[i].end.x += dx; editor.drawing.marks[i].end.y += dy
            lastPoint = p
        } else if let s = draft?.start {
            if event.modifierFlags.contains(.shift) {
                if editor.tool == .line || editor.tool == .arrow {
                    let len = hypot(p.x - s.x, p.y - s.y), a = (atan2(p.y - s.y, p.x - s.x) / (.pi / 4)).rounded() * .pi / 4
                    p = CGPoint(x: s.x + cos(a) * len, y: s.y + sin(a) * len)
                } else {
                    let side = max(abs(p.x - s.x), abs(p.y - s.y))
                    p = CGPoint(x: s.x + (p.x < s.x ? -side : side), y: s.y + (p.y < s.y ? -side : side))
                }
            }
            draft?.end = p
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if editor.tool == .select { editor.dropCheckpointIfUnchanged() }
        guard let m = draft else { return }
        draft = nil
        needsDisplay = true
        guard hypot(m.end.x - m.start.x, m.end.y - m.start.y) > 4 else { return }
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
        default: super.keyDown(with: event)
        }
    }

    // MARK: 텍스트 입력

    private func beginText(at p: CGPoint) {
        textOrigin = p
        let k = transform.a, size = editor.markWidth * 6 * k, v = p.applying(transform)
        let f = NSTextField(frame: CGRect(x: v.x - 2, y: v.y - size * 0.35, width: max(200, bounds.maxX - v.x - 10), height: size * 1.5))
        f.font = .boldSystemFont(ofSize: size)
        f.textColor = NSColor(editor.color)
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.placeholderString = "텍스트"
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
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        editor.checkpoint()
        editor.drawing.marks.append(Mark(tool: .text, start: textOrigin, end: textOrigin,
            color: NSColor(editor.color).usingColorSpace(.sRGB)!.cgColor, width: editor.markWidth, text: text))
    }
}
