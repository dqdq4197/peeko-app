import AppKit

/// 일반 창이 하나라도 열려 있으면 Dock에 나타나고, 모두 닫히면 메뉴 막대 앱으로 돌아간다.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []
    static func present(_ window: NSWindow) {
        open.insert(ObjectIdentifier(window))
        let fresh = NSApp.activationPolicy() != .regular
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if fresh { Moment.after(0.15) { claimMenuBar(window) } }
    }
    /// 메뉴 막대 앱에서 일반 앱으로 바뀌며 나오면 메뉴 막대에 앞 앱의 메뉴가 남는다. 다시 앞으로 불러도 그대로라, Dock에 잠깐 넘겼다가 돌려받는다.
    private static func claimMenuBar(_ window: NSWindow) {
        // 그새 다른 앱으로 옮겨 갔으면 끌어오지 않는다.
        guard window.isVisible, NSApp.isActive, NSWorkspace.shared.menuBarOwningApplication != .current,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let key = NSApp.keyWindow ?? window
        dock.activate()
        Moment.after(0.05) {
            guard window.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            key.makeKeyAndOrderFront(nil)
        }
    }
    static func closed(_ window: NSWindow) {
        open.remove(ObjectIdentifier(window))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

/// 하나만 여는 보조 창.
@MainActor
final class SingleWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let make: () -> NSWindow
    private let closed: () -> Void
    init(closed: @escaping () -> Void = {}, _ make: @escaping () -> NSWindow) { self.closed = closed; self.make = make }
    func show() {
        if window == nil {
            let w = make()
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        AppWindows.present(window!)
    }
    var isOpen: Bool { window != nil }
    func remake() { let f = window?.frame; window?.close(); show(); if let f { window?.setFrame(f, display: true) } }
    func windowWillClose(_ n: Notification) {
        guard let w = window else { return }
        window = nil
        AppWindows.closed(w)
        closed()
    }
}
