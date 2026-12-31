import AppKit
import SwiftUI

/// 항상 위에 떠 있는 이미지. 드래그로 옮기고, 스크롤로 투명도를 바꾸고, 더블클릭으로 닫는다.
/// 클릭 통과를 켜면 마우스가 아래 창으로 지나가고, 모서리의 자물쇠만 눌러서 되돌릴 수 있다.
@MainActor
enum PinWindow {
    private(set) static var pins: [Pin] = []
    static var count: Int { pins.count }
    static var allHidden: Bool { !pins.isEmpty && pins.allSatisfy(\.hidden) }
    static var allThrough: Bool { !pins.isEmpty && pins.allSatisfy(\.through) }

    /// rect를 주면 찍은 자리에 원래 크기 그대로 얹는다.
    @discardableResult
    static func show(_ url: URL, over rect: CGRect? = nil) -> NSWindow? {
        guard let (image, scale) = Library.loadImage(url) else { return nil }
        let screen = NSScreen.main!
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, screen.visibleFrame.width * 0.6 / size.width, screen.visibleFrame.height * 0.6 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let frame = rect ?? CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2, width: size.width, height: size.height)
        let pin = Pin(url: url, image: image, frame: frame)
        pins.append(pin)
        return pin.panel
    }
    /// 하나라도 보이면 모두 숨기고, 모두 숨어 있으면 다시 보인다.
    static func toggleAll() {
        guard !pins.isEmpty else { HUD.show(L("고정한 이미지가 없습니다")); return }
        let hide = !allHidden
        pins.forEach { $0.hidden = hide }
        if hide { HUD.show(L("고정 이미지 \(count)개를 숨겼습니다")) }
    }
    static func setThrough(_ on: Bool) { pins.forEach { $0.through = on } }
    static func close(_ pin: Pin) { pins.removeAll { $0 === pin }; pin.leave() }
    static func closeAll() { pins.forEach(close) }
}

@MainActor
final class Pin {
    let url: URL, panel: KeyPanel
    private let view: PinView
    private var badge: KeyPanel?
    /// 사용자가 스크롤로 정한 투명도. 숨겼다 보여도 그대로 돌아온다.
    var opacity: CGFloat = 1 { didSet { if !hidden { panel.alphaValue = opacity } } }

    /// 마우스가 이미지를 지나 아래 창으로 간다.
    var through = false {
        didSet {
            guard through != oldValue else { return }
            panel.ignoresMouseEvents = through
            view.setHover(false)
            placeBadge()
        }
    }
    var hidden = false {
        didSet {
            guard hidden != oldValue else { return }
            let id = CGWindowID(panel.windowNumber)
            if hidden {
                Capture.visibleWindows.remove(id)
                view.setHover(false)
                placeBadge()
                fade(to: 0) { [weak self] in if self?.hidden == true { self?.panel.orderOut(nil) } }
            } else {
                panel.orderFrontRegardless()
                Capture.visibleWindows.insert(CGWindowID(panel.windowNumber))
                fade(to: opacity)
                placeBadge()
            }
        }
    }

    init(url: URL, image: CGImage, frame: CGRect) {
        self.url = url
        panel = KeyPanel.overlay(frame: frame, level: .floating)
        view = PinView(frame: CGRect(origin: .zero, size: frame.size))
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        panel.contentView = view
        view.pin = self
        view.addControls()
        panel.orderFrontRegardless()
        Capture.visibleWindows.insert(CGWindowID(panel.windowNumber))
    }
    func leave() {
        Capture.visibleWindows.remove(CGWindowID(panel.windowNumber))
        panel.ignoresMouseEvents = true
        badge?.close(); badge = nil
        let p = panel
        fade(to: 0) { p.close() }
    }
    private func fade(to alpha: CGFloat, then: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; panel.animator().alphaValue = alpha }, completionHandler: { MainActor.assumeIsolated(then) })
    }

    /// 이미지가 마우스를 받지 않는 동안에도 누를 수 있도록 자물쇠는 따로 띄운다. 켤 때 누른 단추와 같은 자리다.
    var badgeFrame: CGRect? { badge?.frame }
    private func placeBadge() {
        guard through, !hidden else {
            if let b = badge { panel.removeChildWindow(b); b.close(); badge = nil }
            return
        }
        guard badge == nil else { return }
        let r = view.lockSpot.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        let b = KeyPanel.overlay(frame: r, level: .floating)
        b.contentView = FirstMouseHost(rootView: PinButton(symbol: "lock.fill", label: L("클릭 통과 끄기"), quiet: true) { [weak self] in self?.through = false })
        b.becomesKeyOnlyIfNeeded = true
        b.allowsToolTipsWhenApplicationIsInactive = true
        panel.addChildWindow(b, ordered: .above)
        badge = b
    }
}

private struct PinButton: View {
    let symbol: String, label: String
    /// 이미지를 가리지 않게 평소에는 흐리게 둔다.
    var quiet = false
    let run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(.black.opacity(over ? 0.85 : quiet ? 0.4 : 0.6), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
        .help(label).accessibilityLabel(label)
    }
}

final class PinView: NSView {
    weak var pin: Pin?
    private var controls: [NSView] = []
    override var mouseDownCanMoveWindow: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// 자물쇠가 놓이는 오른쪽 위. 아주 작은 이미지에서는 가운데로 모인다.
    var lockSpot: CGRect {
        let m = min(6, max(0, (min(bounds.width, bounds.height) - 24) / 2))
        return CGRect(x: bounds.maxX - 24 - m, y: bounds.maxY - 24 - m, width: 24, height: 24)
    }
    func addControls() {
        let close = FirstMouseHost(rootView: PinButton(symbol: "xmark", label: L("고정 해제")) { [weak self] in self?.pin.map(PinWindow.close) })
        let lock = FirstMouseHost(rootView: PinButton(symbol: "lock.open.fill", label: L("클릭 통과")) { [weak self] in self?.pin?.through = true })
        lock.frame = lockSpot
        close.frame = lockSpot
        close.frame.origin.x = bounds.maxX - lockSpot.maxX
        controls = bounds.width >= 70 ? [close, lock] : []
        for c in controls { c.alphaValue = 0; c.isHidden = true; addSubview(c) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    func setHover(_ on: Bool) {
        if on { controls.forEach { $0.isHidden = false } }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; controls.forEach { $0.animator().alphaValue = on ? 1 : 0 } }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.controls.forEach { if $0.alphaValue == 0 { $0.isHidden = true } } }
        })
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    override func scrollWheel(with event: NSEvent) {
        guard let pin else { return }
        pin.opacity = min(1, max(0.2, pin.opacity + event.scrollingDeltaY * 0.01))
    }
    override func mouseUp(with event: NSEvent) { if event.clickCount == 2, let pin { PinWindow.close(pin) } }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53, let pin { PinWindow.close(pin) } else { super.keyDown(with: event) } }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let pin else { return nil }
        let menu = NSMenu()
        menu.addItem(BlockItem(L("클릭 통과")) { pin.through = true })
        menu.addItem(BlockItem(L("복사")) { Library.copyToPasteboard(pin.url); HUD.show(L("복사했습니다")) })
        menu.addItem(BlockItem(L("편집")) { AnnotateWindow.open(pin.url) })
        menu.addItem(.separator())
        menu.addItem(BlockItem(L("고정 해제")) { PinWindow.close(pin) })
        if PinWindow.count > 1 {
            menu.addItem(BlockItem(L("모두 숨기기")) { PinWindow.toggleAll() })
            menu.addItem(BlockItem(L("모두 고정 해제")) { PinWindow.closeAll() })
        }
        return menu
    }
}
