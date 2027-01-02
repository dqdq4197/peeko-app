import AppKit

/// 일반 창이 하나라도 열려 있으면 Dock에 나타나고, 모두 닫히면 메뉴 막대 앱으로 돌아간다.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []
    /// 점검과 도구는 끈다. 여럿이 함께 돌며 창을 열 때마다 쓰는 사람의 Dock에 아이콘이 늘어선다.
    static var docked = true
    private static var regular = false { didSet { if docked, regular != oldValue { NSApp.setActivationPolicy(regular ? .regular : .accessory) } } }
    /// 일반 앱으로 바뀐 뒤 아직 메뉴 막대를 넘겨받지 않았는지. 뒤에 연 창이 있으면 앞으로 부르는 창은 나중에 온다.
    private(set) static var unclaimed = false
    /// 기억한 자리나 화면 가운데에 놓되, 먼저 연 창과 똑같이 겹치면 조금씩 비켜 놓는다.
    static func place(_ window: NSWindow, at kept: CGRect?, on area: CGRect) {
        // 가운데는 macOS처럼 조금 위쪽이다.
        let s = window.frame.size, f = kept ?? CGRect(x: (area.midX - s.width / 2).rounded(), y: (area.minY + max(0, area.height - s.height) * 2 / 3).rounded(), width: s.width, height: s.height), step: CGFloat = 24
        if window.frame != f { window.setFrame(f, display: false) }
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
    /// 마지막으로 앞으로 부른 창.
    private static weak var latest: NSWindow?
    /// Dock으로 내려가는 중인 창과, 그사이 다시 앞으로 부른 창. 움직임이 끝날 때까지 macOS는 내려간 창이 아니라고 답하고, 올리라고 해도 듣지 않는다.
    private static var sinking: [ObjectIdentifier: Double] = [:], called: [ObjectIdentifier: Double] = [:]
    private static var watch: [NSObjectProtocol] = []
    private static func watchDock() {
        guard watch.isEmpty else { return }
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (NSWindow) -> Void) {
            watch.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { n in MainActor.assumeIsolated { if let w = n.object as? NSWindow { act(w) } } })
        }
        on(NSWindow.willMiniaturizeNotification) { sinking[ObjectIdentifier($0)] = Moment.now }
        on(NSWindow.didMiniaturizeNotification) { w in
            let id = ObjectIdentifier(w); sinking[id] = nil
            if let t = called.removeValue(forKey: id), Moment.now - t < 10 { w.deminiaturize(nil); w.makeKeyAndOrderFront(nil) }
        }
        on(NSWindow.willCloseNotification) { sinking[ObjectIdentifier($0)] = nil; called[ObjectIdentifier($0)] = nil }
    }
    static func present(_ window: NSWindow, _ how: Arrival = .front) {
        watchDock()
        open.insert(ObjectIdentifier(window))
        if !regular { unclaimed = true }
        regular = true
        switch how {
        case .front: break
        case .behind: window.orderFront(nil); return
        case .dock: sinking[ObjectIdentifier(window)] = Moment.now; window.miniaturize(nil); return
        }
        latest = window
        if window.isMiniaturized { window.deminiaturize(nil) }
        else if let t = sinking.removeValue(forKey: ObjectIdentifier(window)), Moment.now - t < 10 { called[ObjectIdentifier(window)] = t }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if unclaimed { unclaimed = false; Moment.after(0.15) { claimMenuBar(window) } }
    }
    /// 앞에 나왔는데도 메뉴 막대가 다른 앱의 것인지. 그새 다른 앱으로 옮겨 갔으면 끌어오지 않는다. 점검에서는 넘겨받아야 하는 때를 흉내 낸다.
    static var lacks: () -> Bool = { docked && NSApp.isActive && NSWorkspace.shared.menuBarOwningApplication != .current }
    /// 메뉴 막대 앱에서 일반 앱으로 바뀌며 나오면 메뉴 막대에 앞 앱의 메뉴가 남는다. 다시 앞으로 불러도 그대로라, Dock에 잠깐 넘겼다가 돌려받는다.
    private static func claimMenuBar(_ window: NSWindow) {
        guard window.isVisible, lacks(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let called = latest, key = NSApp.keyWindow ?? called ?? window
        dock.activate()
        Moment.after(0.05) {
            // 돌려받는 사이에 새로 부른 창이 있으면 그것이 앞이다.
            let top = latest === called ? key : latest ?? key
            guard top.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            top.makeKeyAndOrderFront(nil)
        }
    }
    static func closed(_ window: NSWindow) {
        open.remove(ObjectIdentifier(window))
        if open.isEmpty { regular = false }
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
