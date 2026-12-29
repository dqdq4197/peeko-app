import AppKit

/// 일반 창이 하나라도 열려 있으면 Dock에 나타나고, 모두 닫히면 메뉴 막대 앱으로 돌아간다.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []
    /// 일반 앱으로 바뀐 뒤 아직 메뉴 막대를 넘겨받지 않았는지. 뒤에 연 창이 있으면 앞으로 부르는 창은 나중에 온다.
    private(set) static var unclaimed = false
    /// 기억한 자리나 화면 가운데에 놓되, 먼저 연 창과 똑같이 겹치면 조금씩 비켜 놓는다.
    static func place(_ window: NSWindow, at kept: CGRect? = nil) {
        if let kept { window.setFrame(kept, display: false) } else { window.center() }
        guard let area = WindowSeat.trial?.first ?? (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let f = window.frame, step: CGFloat = 24
        let taken = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }.map { CGPoint(x: $0.frame.minX, y: $0.frame.maxY) }
        window.setFrameOrigin(spot(f, in: area, step: step, taken: taken))
    }
    nonisolated static func spot(_ f: CGRect, in area: CGRect, step: CGFloat, taken: [CGPoint]) -> CGPoint {
        // 아래 오른쪽으로 비키다가 화면 끝에 닿으면 위 왼쪽에서 이어 간다.
        // 화면 폭을 다 채운 창은 옆으로 비킬 곳이 없으므로 위아래로만 비킨다.
        let all = Array(0...20) + (1...20).map { -$0 }
        for (side, i) in all.map({ (step, $0) }) + all.map({ (0, $0) }) {
            let r = f.offsetBy(dx: CGFloat(i) * side, dy: -CGFloat(i) * step)
            guard i == 0 || area.contains(r) else { continue }
            if !taken.contains(where: { abs($0.x - r.minX) < step / 2 && abs($0.y - r.maxY) < step / 2 }) { return r.origin }
        }
        return f.origin
    }
    /// 앞으로 부르기, 쓰던 앱과 창을 가리지 않고 열기, Dock에 내려 두기.
    enum Arrival { case front, behind, dock }
    static func present(_ window: NSWindow, _ how: Arrival = .front) {
        open.insert(ObjectIdentifier(window))
        if NSApp.activationPolicy() != .regular { unclaimed = true }
        NSApp.setActivationPolicy(.regular)
        switch how {
        case .front: break
        case .behind: window.orderFront(nil); return
        case .dock: window.miniaturize(nil); return
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if unclaimed { unclaimed = false; Moment.after(0.15) { claimMenuBar(window) } }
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
