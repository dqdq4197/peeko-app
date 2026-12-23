import AppKit
import UniformTypeIdentifiers

/// 이미지를 끌고 있을 때 어디에 붙을지 보여 주는 표시. 자리가 바뀌면 미끄러져 간다.
final class DropHint: NSView {
    private let label = NSTextField(labelWithString: ""), pill = NSView()
    private var showing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10; layer?.borderWidth = 2
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 13; pill.layer?.backgroundColor = CGColor(gray: 0.13, alpha: 0.97)
        label.font = .systemFont(ofSize: 12, weight: .semibold); label.textColor = .white
        pill.addSubview(label); addSubview(pill)
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ r: CGRect, _ text: String) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor
        }
        label.stringValue = text
        label.sizeToFit()
        let w = label.frame.width + 24, spot = CGRect(x: (r.width - w) / 2, y: (r.height - 26) / 2, width: w, height: 26)
        label.setFrameOrigin(CGPoint(x: 12, y: (26 - label.frame.height) / 2))
        if !showing { frame = r; pill.frame = spot }
        showing = true
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.18
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().frame = r; pill.animator().frame = spot
            animator().alphaValue = 1
        }
    }
    func hide() {
        showing = false
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; animator().alphaValue = 0 }
    }
}

extension CanvasView {
    static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    /// 놓은 곳에 따라 가장자리 쪽이면 옆에 붙이고, 안쪽이면 그 자리에 얹는다.
    static func side(at p: CGPoint, in r: CGRect) -> Side {
        let x = (p.x - r.minX) / r.width, y = (p.y - r.minY) / r.height
        let near: [(Side, CGFloat)] = [(.left, x), (.right, 1 - x), (.bottom, y), (.top, 1 - y)]
        let best = near.min { $0.1 < $1.1 }!
        return best.1 < 0.24 ? best.0 : .over
    }
    static func hintRect(_ side: Side, _ r: CGRect, at p: CGPoint) -> CGRect {
        let w = r.width * 0.24, h = r.height * 0.24
        switch side {
        case .left: return CGRect(x: r.minX, y: r.minY, width: w, height: r.height)
        case .right: return CGRect(x: r.maxX - w, y: r.minY, width: w, height: r.height)
        case .bottom: return CGRect(x: r.minX, y: r.minY, width: r.width, height: h)
        case .top: return CGRect(x: r.minX, y: r.maxY - h, width: r.width, height: h)
        case .over: return CGRect(x: p.x - r.width / 4, y: p.y - r.height / 4, width: r.width / 2, height: r.height / 2)
        }
    }
    private static func files(_ pb: NSPasteboard) -> [URL] {
        (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL]) ?? []
    }
    static func holdsImage(_ pb: NSPasteboard) -> Bool {
        if !files(pb).isEmpty { return true }
        return pb.availableType(from: [.fileURL]) == nil && pb.availableType(from: [.png, .tiff]) != nil
    }
    /// 붙여넣기와 끌어 놓기가 함께 쓴다.
    func take(_ pb: NSPasteboard, side: Side?, at p: CGPoint?) {
        let files = Self.files(pb), data = files.isEmpty ? pb.data(forType: .png) ?? pb.data(forType: .tiff) : nil
        commitText()
        load({ files.isEmpty ? [data.flatMap { Insert.load($0) }].compactMap { $0 } : files.compactMap { Insert.load($0) } }, side: side, at: p)
    }
    func chooseImages() {
        commitText()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = true
        panel.message = "함께 넣을 이미지를 고르세요. 여러 장을 고르면 차례로 붙습니다."
        panel.prompt = "넣기"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        load({ urls.compactMap { Insert.load($0) } }, side: nil, at: nil)
    }
    private func load(_ read: @escaping @Sendable () -> [Insert], side: Side?, at p: CGPoint?) {
        Task {
            let images = await Task.detached(priority: .userInitiated, operation: read).value
            editor.insert(images, side, at: p)
            window?.makeFirstResponder(self)
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard Self.holdsImage(sender.draggingPasteboard) else { return [] }
        let v = convert(sender.draggingLocation, from: nil), r = editor.renderer.contentRect(editor.drawing).applying(transform)
        let side = Self.side(at: v, in: r)
        dropHint.show(Self.hintRect(side, r, at: v), side.name)
        return .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropHint.hide() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dropHint.hide() }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard Self.holdsImage(sender.draggingPasteboard) else { return false }
        let v = convert(sender.draggingLocation, from: nil), r = editor.renderer.contentRect(editor.drawing).applying(transform)
        take(sender.draggingPasteboard, side: Self.side(at: v, in: r), at: v.applying(transform.inverted()))
        return true
    }
}
