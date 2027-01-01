import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    /// 메뉴 막대의 아이콘.
    private(set) static weak var icon: NSStatusBarButton?
    lazy var recent = RecentMenu { [weak self] in self?.edit($0) }
    struct Command { let title: String, url: String, key: Int?; var next: String? = nil; let run: () -> Void }

    /// 처음부터 켜 두는 단축키. 나머지는 쓰는 사람이 정한다.
    static let given: Set = ["capture-text", "capture-fullscreen", "capture-area", "record-area", "scrolling-capture", "capture-window"]
    lazy var commands: [Command] = [
        Command(title: L("영역 캡처"), url: "capture-area", key: kVK_ANSI_4, run: { Actions.area() }),
        Command(title: L("영역 캡처하고 편집"), url: "capture-area-edit", key: kVK_ANSI_E, next: L("편집"), run: { Actions.area(then: .edit) }),
        Command(title: L("영역 캡처하고 화면에 고정"), url: "capture-area-pin", key: kVK_ANSI_P, next: L("화면에 고정"), run: { Actions.area(then: .pin) }),
        Command(title: L("영역 캡처하고 바로 저장"), url: "capture-area-save", key: kVK_ANSI_S, next: L("바로 저장"), run: { Actions.area(then: .save) }),
        Command(title: L("영역 조절해서 캡처"), url: "capture-adjust", key: kVK_ANSI_1, run: Actions.adjust),
        Command(title: L("이전 영역 다시 캡처"), url: "capture-previous-area", key: kVK_ANSI_8, run: Actions.previousArea),
        Command(title: L("창 캡처"), url: "capture-window", key: kVK_ANSI_7, run: Actions.window),
        Command(title: L("전체 화면 캡처"), url: "capture-fullscreen", key: kVK_ANSI_3, run: Actions.fullscreen),
        Command(title: L("스크롤 캡처"), url: "scrolling-capture", key: kVK_ANSI_6, run: Actions.scrolling),
        Command(title: L("텍스트 복사(OCR)"), url: "capture-text", key: kVK_ANSI_2, run: { Actions.text() }),
        Command(title: L("줄바꿈 없이 텍스트 복사"), url: "capture-text-line", key: kVK_ANSI_T, run: { Actions.text(breaks: false) }),
        Command(title: L("영역 녹화"), url: "record-area", key: kVK_ANSI_5, run: Actions.record),
        Command(title: L("전체 화면 녹화"), url: "record-screen", key: nil, run: Actions.recordScreen),
        Command(title: L("데스크탑 아이콘 숨기기"), url: "toggle-desktop-icons", key: kVK_ANSI_9, run: DesktopIcons.toggle),
        Command(title: L("고정 이미지 숨기기/보이기"), url: "toggle-pins", key: kVK_ANSI_H, run: PinWindow.toggleAll),
        Command(title: L("마지막 카드 다시 보기"), url: "restore-last-capture", key: kVK_ANSI_0, run: { QuickAccess.shared.restoreLast() }),
        Command(title: L("캡처 선반"), url: "toggle-shelf", key: kVK_ANSI_R, run: Shelf.toggle),
        Command(title: L("캡처 기록 보기"), url: "open-history", key: nil, run: HistoryWindow.show),
        Command(title: L("클립보드 이미지 편집"), url: "edit-clipboard", key: kVK_ANSI_V, run: ClipboardImage.edit),
    ]

    #if TOOLS
    /// 손으로 돌리는 시험. 앱은 점검 코드를 모르므로 켤 때 넣어 준다.
    static var tools: ((AppDelegate, [String], NSMenu) -> Void)?
    #endif
    /// 개발용 빌드로 시험하는 중. 이때는 사용자의 자료를 건드리지 않는다.
    private var trying: Bool {
        #if TOOLS
        CommandLine.arguments.contains { $0.hasSuffix("-test") }
        #else
        false
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Pref.autoCopy: true, Pref.systemAudio: true, Pref.loupe: true,
                                                 Pref.recordCountdown: 3, Pref.recordClicks: true, Pref.recordDim: true, Pref.recordRaw: true, Pref.recordBar: true, Pref.cardFollows: true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        Self.icon = statusItem.button
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        Recorder.onChange = { [weak self] in self?.updateIcon() }
        Updates.shared.onFound = { [weak self] in self?.updateIcon() }
        Shortcuts.shared.load(commands.map { c in .init(id: c.url, title: c.title, standard: Self.given.contains(c.url) ? c.key.map { KeyCombo($0) } : nil, older: c.key.map { KeyCombo($0) }, run: c.run) })
        installMainMenu()
        #if TOOLS
        Self.tools?(self, CommandLine.arguments, menu)
        #endif
        if !trying {
            Look.atLaunch(); Updates.shared.start(); Agent.sync()
            WelcomeWindow.showIfNew(); Rescue.atLaunch(); Task { await Comeback.restore() }
            Task.detached(priority: .background) { Ties.tidy(); RawStore.tidy(); MusicStore.tidy(); Joined.tidy(); RawSlim.resume(); FilmPack.tidy() }
            VaultKeeper.shared.start()
            // 시작 안내에는 권한 단계가 따로 있다.
            if UserDefaults.standard.bool(forKey: Pref.welcomed) { PermissionWindow.atLaunch() }
            // 다른 권한을 켜다 다시 열렸거나 시작 안내로 이어지는 때.
            PermitCard.resume()
        }
        ready()
    }

    private func updateIcon() {
        let name = Recorder.current == nil ? "camera.viewfinder" : "record.circle.fill"
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: "Peeko")
        statusItem.button?.image = Recorder.current == nil && Updates.shared.found != nil ? icon.map(MenuIcon.dotted) : icon
    }

    // MARK: peeko:// 명령

    /// 앱이 준비를 마치기 전에 받은 것. macOS는 꺼져 있던 앱을 켤 때 파일부터 넘긴다.
    private(set) var early: [URL]? = []
    func ready() {
        guard let urls = early else { return }
        early = nil
        if !urls.isEmpty { application(NSApp, open: urls) }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if early != nil { early! += urls; return }
        edit(urls.filter(\.isFileURL))
        for url in urls {
            guard url.scheme == "peeko", let c = commands.first(where: { $0.url == url.host }) else { continue }
            UrlGate.shared.take(c)
        }
    }

    /// 창이 다른 창 뒤나 스테이지 매니저의 줄에 있을 때 앱을 다시 열면 앞으로 나온다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if trying { return true }
        if WelcomeWindow.recall() { return false }
        if PermissionWindow.isOpen { PermissionWindow.show(); return false }
        return true
    }

    func applicationWillTerminate(_ note: Notification) { Comeback.leave() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WelcomeWindow.quitting = true
        guard let r = Recorder.current else { return .terminateNow }
        Task { await r.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
