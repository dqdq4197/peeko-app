import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    struct Command { let title: String, url: String, key: Int?; var next: String? = nil; let run: () -> Void }

    lazy var commands: [Command] = [
        Command(title: "영역 캡처", url: "capture-area", key: kVK_ANSI_4, run: { Actions.area() }),
        Command(title: "영역 캡처하고 편집", url: "capture-area-edit", key: kVK_ANSI_E, next: "편집", run: { Actions.area(then: .edit) }),
        Command(title: "영역 캡처하고 화면에 고정", url: "capture-area-pin", key: kVK_ANSI_P, next: "화면에 고정", run: { Actions.area(then: .pin) }),
        Command(title: "영역 캡처하고 바로 저장", url: "capture-area-save", key: kVK_ANSI_S, next: "바로 저장", run: { Actions.area(then: .save) }),
        Command(title: "영역 조절해서 캡처", url: "capture-adjust", key: kVK_ANSI_1, run: Actions.adjust),
        Command(title: "이전 영역 다시 캡처", url: "capture-previous-area", key: kVK_ANSI_8, run: Actions.previousArea),
        Command(title: "창 캡처", url: "capture-window", key: kVK_ANSI_7, run: Actions.window),
        Command(title: "전체 화면 캡처", url: "capture-fullscreen", key: kVK_ANSI_3, run: Actions.fullscreen),
        Command(title: "스크롤 캡처", url: "scrolling-capture", key: kVK_ANSI_6, run: Actions.scrolling),
        Command(title: "텍스트 복사(OCR)", url: "capture-text", key: kVK_ANSI_2, run: { Actions.text() }),
        Command(title: "줄바꿈 없이 텍스트 복사", url: "capture-text-line", key: kVK_ANSI_T, run: { Actions.text(breaks: false) }),
        Command(title: "영역 녹화", url: "record-area", key: kVK_ANSI_5, run: Actions.record),
        Command(title: "전체 화면 녹화", url: "record-screen", key: nil, run: Actions.recordScreen),
        Command(title: "데스크탑 아이콘 숨기기", url: "toggle-desktop-icons", key: kVK_ANSI_9, run: DesktopIcons.toggle),
        Command(title: "고정 이미지 숨기기/보이기", url: "toggle-pins", key: kVK_ANSI_H, run: PinWindow.toggleAll),
        Command(title: "마지막 카드 다시 보기", url: "restore-last-capture", key: kVK_ANSI_0, run: { QuickAccess.shared.restoreLast() }),
        Command(title: "캡처 선반", url: "toggle-shelf", key: kVK_ANSI_R, run: Shelf.toggle),
        Command(title: "캡처 기록 보기", url: "open-history", key: nil, run: HistoryWindow.show),
        Command(title: "클립보드 이미지 편집", url: "edit-clipboard", key: kVK_ANSI_V, run: ClipboardImage.edit),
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
        // 설정과 보관함을 읽기 전에 옛 이름의 자료부터 이어받는다.
        if !trying, !Handover.atLaunch() { exit(0) }
        UserDefaults.standard.register(defaults: [Pref.autoCopy: true, Pref.systemAudio: true, Pref.loupe: true,
                                                 Pref.recordCountdown: 3, Pref.recordClicks: true, Pref.recordDim: true, Pref.recordRaw: true, Pref.recordBar: true, Pref.cardFollows: true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        Recorder.onChange = { [weak self] in self?.updateIcon() }
        Updates.shared.onFound = { [weak self] in self?.updateIcon() }
        Shortcuts.shared.load(commands.map { c in .init(id: c.url, title: c.title, standard: c.key.map { KeyCombo($0) }, run: c.run) })
        installMainMenu()
        #if TOOLS
        Self.tools?(self, CommandLine.arguments, menu)
        #endif
        if !trying {
            Look.atLaunch(); Updates.shared.start(); Agent.sync()
            WelcomeWindow.showIfNew(); Rescue.atLaunch(); AnnotateWindow.reopen()
            Task.detached(priority: .background) { Ties.tidy(); RawStore.tidy(); MusicStore.tidy(); Joined.tidy(); RawSlim.resume(); FilmPack.tidy() }
            VaultKeeper.shared.start()
            // 시작 안내에는 권한 단계가 따로 있다.
            if UserDefaults.standard.bool(forKey: Pref.welcomed) { PermissionWindow.atLaunch() }
        }
    }

    private func updateIcon() {
        let name = Recorder.current == nil ? "camera.viewfinder" : "record.circle.fill"
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: "Peeko")
        statusItem.button?.image = Recorder.current == nil && Updates.shared.found != nil ? icon.map(MenuIcon.dotted) : icon
    }

    // MARK: peeko:// 명령

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL { edit(url); continue }
            guard url.scheme == "peeko", let c = commands.first(where: { $0.url == url.host }) else { continue }
            if !UserDefaults.standard.bool(forKey: Pref.urlAllowed) {
                let alert = NSAlert()
                alert.messageText = "다른 앱이 Peeko를 실행하려고 합니다"
                alert.informativeText = "요청한 동작: \(c.title)\n허용하면 앞으로 다른 앱이 묻지 않고 캡처와 녹화를 시작할 수 있습니다."
                alert.addButton(withTitle: "허용 안 함")
                alert.addButton(withTitle: "허용")
                NSApp.activate(ignoringOtherApps: true)
                guard alert.runModal() == .alertSecondButtonReturn else { continue }
                UserDefaults.standard.set(true, forKey: Pref.urlAllowed)
            }
            c.run()
        }
    }

    func applicationWillTerminate(_ note: Notification) { MovieNote.flush(); AnnotateWindow.keepAll() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WelcomeWindow.quitting = true
        guard let r = Recorder.current else { return .terminateNow }
        Task { await r.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
