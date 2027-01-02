import AppKit
import SwiftUI

/// 권한을 켜고, 쓰던 단축키로 진짜 첫 장을 찍어 본다.
@MainActor
final class WelcomeModel: ObservableObject {
    enum Step: Int, CaseIterable { case hello, permission, keys, done }
    /// 단축키 단계에서 지금 할 일.
    enum Keys { case offer, manual, press, took, set }
    @Published private(set) var step: Step
    @Published private(set) var allowed: Bool
    @Published private(set) var asked = false
    /// 첫 캡처에 성공했는지.
    @Published private(set) var shot = false
    /// 첫 장. 클립보드에만 넣었으면 없다.
    @Published private(set) var photo: (image: CGImage, url: URL)?
    /// 권한을 켜러 다른 앱에 다녀왔는지. 그래도 꺼져 있으면 다시 여는 단추를 보여 준다.
    @Published private(set) var returned = false
    /// 켰지만 앱을 다시 열어야 적용되는지.
    @Published private(set) var turned = false
    private var left = false
    @Published private(set) var taking = false
    @Published private(set) var canceled = false
    /// 단축키를 넘겨받지 않겠다고 했는지. 그래도 지금 단축키로 첫 장은 찍어 본다.
    @Published private(set) var later = false
    /// 창이 열리는 중인지. 아이콘이 눈을 감고 모서리를 기다린다.
    @Published var opening = false
    let setup: KeySetup
    private let defaults: UserDefaults
    private let permission: () -> Bool, fresh: @MainActor () -> Bool, request: () -> Void, capture: () async -> Actions.Shot

    init(setup: KeySetup, defaults: UserDefaults = .standard, permission: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() }, fresh: @escaping @MainActor () -> Bool = { PermitWatch.shared.turned(.screen) },
         request: @escaping @MainActor () -> Void = { _ = CGRequestScreenCaptureAccess(); SystemSettings.point() }, capture: @escaping () async -> Actions.Shot) {
        self.setup = setup; self.defaults = defaults; self.permission = permission; self.fresh = fresh; self.request = request; self.capture = capture
        allowed = permission()
        step = Step(rawValue: defaults.integer(forKey: Pref.welcomeStep)) ?? .hello
        // 권한을 켜려고 다시 열렸다. 켰으면 눈을 뜨는 것부터, 아니면 마저 켜는 것부터 이어 간다.
        if step == .permission { asked = true }
    }
    var keys: Keys {
        if setup.state == .manual { return .manual }
        if setup.state == .off, !later { return .offer }
        return !allowed ? .set : shot ? .took : .press
    }
    /// 넘겨받을 단축키를 늘어놓을지.
    var listsKeys: Bool { keys == .offer || setup.state == .on }
    func go(_ s: Step) {
        // 이미 켜져 있으면 물어볼 것이 없다.
        show(s == .permission && allowed ? .keys : s)
    }
    /// 지나온 단계를 다시 본다.
    func back(_ s: Step) {
        guard s.rawValue < step.rawValue else { return }
        later = false   // 단축키를 다시 보러 왔으면 다시 묻는다
        show(s)
    }
    private func show(_ s: Step) {
        canceled = false; step = s
        defaults.set(step.rawValue, forKey: Pref.welcomeStep)   // 권한 때문에 다시 열려도 이어서 한다
    }
    func ask() {
        if asked { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) } else { asked = true; request() }
    }
    /// 넘겨받지 않고 넘어간다.
    func skipKeys() {
        giveBack()
        later = true
        if !allowed { go(.done) }
    }
    func take() async {
        guard !taking else { return }
        taking = true; canceled = false
        // 키가 눌린 것이 보인 뒤에 비킨다.
        try? await Moment.wait(0.22)
        switch await capture() {
        case .cancelled: canceled = true
        case .none: photo = nil; shot = true
        case let .file(url): photo = Library.loadImage(url).map { ($0.image, url) }; shot = true
        }
        taking = false
    }
    /// 다른 앱으로 갔다가 돌아왔다.
    func away() { if asked { left = true } }
    func back() { if left, !allowed { returned = true } }
    func tick() {
        if !allowed, permission() { allowed = true }
        let t = !allowed && asked && fresh()
        if t != turned { turned = t }
        setup.check()
    }
    /// 창을 닫았다. 권한을 켜기 전에 닫았으면 마친 것이 아니므로, 다음에 켜면 하던 곳에서 다시 나온다.
    func closed() {
        if !defaults.bool(forKey: Pref.welcomed), !allowed, step == .hello || step == .permission { giveBack(); return }
        finished()
    }
    /// 끄다가 만 macOS 단축키를 돌려준다.
    private func giveBack() { if setup.state == .manual { setup.restore() } }
    func finished() {
        giveBack()
        defaults.set(true, forKey: Pref.welcomed)
        defaults.removeObject(forKey: Pref.welcomeStep)
    }
}

/// 처음 열었을 때 한 번 나오는 안내. 설정에서 다시 열 수 있다.
@MainActor
enum WelcomeWindow {
    private static var model: WelcomeModel?
    private static weak var window: NSWindow?
    static let spot = PermitSpot()
    /// 권한 때문에 앱이 다시 열릴 때는 끝난 것으로 치지 않는다.
    static var quitting = false
    private static let single = SingleWindow(closed: { if !quitting { model?.closed() }; model = nil; PermitCard.drop(.screen) }) {
        let m = WelcomeModel(setup: .shared) {
            // 찍는 동안에는 비켜 있다가, 카드가 자리를 잡으면 돌아온다.
            guard let window else { return .cancelled }
            await leave(window)
            let shot = await Actions.firstArea()
            if case .cancelled = shot {} else { try? await Moment.wait(0.9) }
            NSApp.activate(ignoringOtherApps: true)
            comeBack(window)
            return shot
        }
        model = m
        // 처음부터 볼 때만 영역을 고르듯 열린다. 이어 볼 때는 바로 보인다.
        if m.step == .hello, !Motion.still { m.opening = true }
        let w = make(m, close: leaveForGood)
        if m.opening { w.alphaValue = 0 }
        window = w
        return w
    }
    /// 점검도 이 창을 쓴다.
    static func make(_ m: WelcomeModel, close: @escaping (NSWindow) -> Void) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: WelcomeView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = L("Peeko 시작하기")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: WelcomeView(model: m, setup: m.setup, close: { [weak w] in if let w { close(w) } }))
        host.sizingOptions = []   // 제목 막대 높이만큼 창이 저절로 커지지 않게 한다
        w.contentView = host
        return w
    }
    static func show() {
        let new = !single.isOpen
        single.show()
        guard new, let m = model, let w = window, m.opening else { return }
        // 눈을 감은 모습이 그려진 뒤에 뜬다.
        Moment.after(0.05) {
            guard w.isVisible else { return }
            WelcomeOpening.run(w, landing: WelcomeView.landing) { m.opening = false }
        }
    }
    /// 첫 장을 찍어 볼 차례에 영역 캡처를 부르면 안내가 받아 창을 비키고 찍는다.
    static func takes() -> Bool {
        guard let m = model, m.step == .keys, m.keys == .press else { return false }
        Task { await m.take() }
        return true
    }
    /// 마치고 닫는다. 창이 메뉴 막대의 아이콘으로 들어간다.
    private static func leaveForGood(_ w: NSWindow) {
        let icon = AppDelegate.icon
        _ = WelcomeLeaving.run(w, to: icon.flatMap(spot(of:))) {
            icon?.highlight(true)
            Moment.after(0.45) { icon?.highlight(false) }
        }
        w.close()
    }
    /// 메뉴 막대에 보이는 아이콘의 자리. 자리가 없어 가려졌으면 nil.
    private static func spot(of b: NSStatusBarButton) -> CGRect? {
        guard let w = b.window, w.occlusionState.contains(.visible), NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) }) else { return nil }
        return w.frame.insetBy(dx: 4, dy: 3)
    }

    private static var still: Bool { Motion.still }
    /// 화면을 찍기 전에 옅어지며 비킨다. 완전히 사라진 뒤에 돌아온다.
    static func leave(_ w: NSWindow) async {
        await NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.16
            c.timingFunction = CAMediaTimingFunction(name: .easeIn)
            w.animator().alphaValue = 0
        }
        w.orderOut(nil)
        try? await Moment.wait(0.08)
    }
    /// 살짝 아래에서 떠오르며 제자리로 돌아온다.
    static func comeBack(_ w: NSWindow) {
        let home = w.frame
        w.alphaValue = 0
        if !still { w.setFrame(home.offsetBy(dx: 0, dy: -14), display: false) }
        w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0.12 : 0.36
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            w.animator().alphaValue = 1
            if !still { w.animator().setFrame(home, display: true) }
        }
    }
    /// 켜져 있는 앱을 다시 열었다. 보고 있던 안내를 앞으로 부르고, 마치지 않았으면 이어서 보여 준다.
    static func recall() -> Bool {
        // 찍느라 비켜 있을 때는 그대로 둔다.
        if model?.taking == true { return true }
        guard model != nil || !UserDefaults.standard.bool(forKey: Pref.welcomed) else { return false }
        show(); return true
    }
    static func showIfNew() { if !UserDefaults.standard.bool(forKey: Pref.welcomed) { show() } }

    /// 화면 기록 권한은 앱을 다시 열어야 적용된다.
    /// quiet면 다른 앱을 쓰고 있을 때 그 앞으로 나오지 않는다.
    static func relaunch(quiet: Bool = false, failed: @escaping @MainActor () -> Void = {}) {
        // 새 앱이 먼저 켜지므로, 기다릴 것이 있다고 미리 적어 둔다.
        let active = NSApp.isActive
        Comeback.due = true; Comeback.active = active; Comeback.save()
        let c = NSWorkspace.OpenConfiguration()
        c.activates = active || !quiet
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { app, _ in
            DispatchQueue.main.async { if app != nil { NSApp.terminate(nil) } else { Comeback.due = false; Comeback.settings = false; Comeback.active = nil; Comeback.drop(); failed() } }
        }
    }
}
