import AppKit

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    static func overlay(frame: CGRect, level: NSWindow.Level) -> KeyPanel {
        let p = KeyPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.level = level
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

enum SelectionResult {
    case area(CGRect, NSScreen, CGImage)
    case window(CGWindowID, NSScreen)
}

/// 모든 화면을 먼저 찍어 고정한 뒤, 그 위에서 영역이나 창을 고르게 한다.
@MainActor
final class SelectionOverlay {
    enum Mode { case area, window }
    private static var current: SelectionOverlay?

    private var panels: [KeyPanel] = []
    private var continuation: CheckedContinuation<SelectionResult?, Never>?

    static func pick(_ mode: Mode, hint: String) async throws -> SelectionResult? {
        guard current == nil else { return nil }
        let overlay = SelectionOverlay()
        current = overlay
        defer { current = nil }
        let content = try await Capture.content()
        var shots: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            shots.append((screen, try await Capture.image(of: screen, content: content)))
        }
        return await overlay.run(mode, shots: shots, hint: hint)
    }

    private func run(_ mode: Mode, shots: [(NSScreen, CGImage)], hint: String) async -> SelectionResult? {
        let windows = mode == .window ? Capture.windowsFrontToBack() : []
        for (screen, image) in shots {
            let panel = KeyPanel.overlay(frame: screen.frame, level: .screenSaver)
            let view = SelectionView(screen: screen, image: image, mode: mode, windows: windows, hint: hint)
            view.onFinish = { [weak self] in self?.finish($0) }
            panel.contentView = view
            panel.acceptsMouseMovedEvents = true
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let mouse = NSEvent.mouseLocation
        let key = panels.first { $0.frame.contains(mouse) } ?? panels.first
        key?.makeKey()
        key?.makeFirstResponder(key?.contentView)
        NSCursor.crosshair.push()
        return await withCheckedContinuation { continuation = $0 }
    }

    private func finish(_ result: SelectionResult?) {
        guard let c = continuation else { return }
        continuation = nil
        NSCursor.pop()
        panels.forEach { $0.close() }
        panels = []
        c.resume(returning: result)
    }
}

private final class SelectionView: NSView {
    let screen: NSScreen
    let image: CGImage
    let mode: SelectionOverlay.Mode
    let windows: [(id: CGWindowID, frame: CGRect)]
    let hint: String
    var onFinish: ((SelectionResult?) -> Void)?
    private var anchor: CGPoint?
    private var selection = CGRect.zero
    private var cursor: CGPoint?
    private var hovered: (id: CGWindowID, frame: CGRect)?

    init(screen: NSScreen, image: CGImage, mode: SelectionOverlay.Mode,
         windows: [(id: CGWindowID, frame: CGRect)], hint: String) {
        self.screen = screen; self.image = image; self.mode = mode
        self.windows = windows; self.hint = hint
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) }
    }
    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }

    override func mouseMoved(with event: NSEvent) {
        cursor = event.locationInWindow
        if mode == .window {
            let global = CGPoint(x: event.locationInWindow.x + screen.frame.minX,
                                 y: event.locationInWindow.y + screen.frame.minY)
            hovered = windows.first { $0.frame.contains(global) }
        }
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { cursor = nil; hovered = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        if mode == .window {
            mouseMoved(with: event)
            if let hovered { onFinish?(.window(hovered.id, screen)) }
            return
        }
        anchor = event.locationInWindow
        selection = .zero
    }
    override func mouseDragged(with event: NSEvent) {
        guard let a = anchor else { return }
        let p = event.locationInWindow
        cursor = p
        selection = CGRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(a.x - p.x), height: abs(a.y - p.y))
            .intersection(bounds).integral
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        anchor = nil
        guard selection.width >= 4, selection.height >= 4 else { selection = .zero; needsDisplay = true; return }
        let scaleX = CGFloat(image.width) / bounds.width, scaleY = CGFloat(image.height) / bounds.height
        let px = CGRect(x: selection.minX * scaleX, y: (bounds.height - selection.maxY) * scaleY,
                        width: selection.width * scaleX, height: selection.height * scaleY).integral
        guard let cropped = image.cropping(to: px) else { onFinish?(nil); return }
        onFinish?(.area(selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), screen, cropped))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: bounds)
        var hole = selection
        if mode == .window {
            hole = hovered.map { $0.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) } ?? .zero
        }
        let dim = NSBezierPath(rect: bounds)
        if !hole.isEmpty { dim.append(NSBezierPath(rect: hole)); dim.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.35).setFill()
        dim.fill()
        if !hole.isEmpty {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: hole.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            border.stroke()
        }
        if mode == .area, let c = cursor {
            if hole.isEmpty {
                NSColor.white.withAlphaComponent(0.6).setFill()
                NSRect(x: c.x, y: 0, width: 1, height: bounds.height).fill(using: .sourceOver)
                NSRect(x: 0, y: c.y, width: bounds.width, height: 1).fill(using: .sourceOver)
            } else {
                label("\(Int(hole.width)) × \(Int(hole.height))",
                      at: CGPoint(x: hole.midX, y: hole.minY > 40 ? hole.minY - 20 : hole.minY + 20))
            }
        }
        if hole.isEmpty { label(hint + "  ·  Esc 취소", at: CGPoint(x: bounds.midX, y: bounds.height - 80)) }
    }

    private func label(_ text: String, at center: CGPoint) {
        let s = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white])
        let size = s.size()
        let box = CGRect(x: center.x - size.width / 2 - 9, y: center.y - size.height / 2 - 5,
                         width: size.width + 18, height: size.height + 10)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        s.draw(at: CGPoint(x: box.minX + 9, y: box.minY + 5))
    }
}
