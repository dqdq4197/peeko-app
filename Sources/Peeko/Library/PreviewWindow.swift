import AppKit

/// 카드에서 Space로 여는 크게 보기. 클릭, Space, Esc로 닫는다.
@MainActor
enum PreviewWindow {
    private static var panel: KeyPanel?
    static var isOpen: Bool { panel != nil }
    /// 닫을 때 한 번 부른다.
    static var onClose: (() -> Void)?
    static func toggle(_ url: URL) {
        if panel != nil { close(); return }
        guard let (image, scale) = Library.loadImage(url),
              let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame else { return }
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, area.width * 0.8 / size.width, area.height * 0.8 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        let p = KeyPanel.overlay(frame: frame.insetBy(dx: size.width * 0.04, dy: size.height * 0.04), level: .floating)
        p.hasShadow = true
        let view = PreviewView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.cornerRadius = 8
        view.layer?.masksToBounds = true
        p.contentView = view
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(view)
        panel = p
        Motion.move(p, to: frame, alpha: 1, seconds: 0.2, curve: Motion.smooth)
    }
    static func close() {
        guard let p = panel else { return }
        panel = nil
        let after = onClose
        onClose = nil
        after?()
        Motion.move(p, to: p.frame, alpha: 0, seconds: 0.12, curve: Motion.leave) { p.close() }
    }
}

private final class PreviewView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { PreviewWindow.close() }
    override func keyDown(with event: NSEvent) {
        if [49, 53].contains(event.keyCode) { PreviewWindow.close() } else { super.keyDown(with: event) }
    }
}
