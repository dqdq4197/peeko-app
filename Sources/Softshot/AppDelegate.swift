import AppKit
import Carbon.HIToolbox

enum Pref {
    static let autoCopy = "autoCopy", systemAudio = "systemAudio", microphone = "microphone"
    static let urlAllowed = "urlCommandsAllowed", lastArea = "lastArea", loupe = "loupe"
}

@MainActor
enum Actions {
    static func deliver(_ image: CGImage, scale: CGFloat) {
        let url = Library.newURL("png")
        do {
            try Library.writePNG(image, to: url, scale: scale)
            if UserDefaults.standard.bool(forKey: Pref.autoCopy) { Library.copyToPasteboard(url) }
            QuickAccess.shared.show(url)
        } catch { HUD.show(error.localizedDescription) }
    }

    private static func perform(_ work: @escaping () async throws -> Void) {
        guard Capture.ensurePermission() else { return }
        Task { do { try await work() } catch { HUD.show("캡처 실패: \(error.localizedDescription)") } }
    }

    private static func pickArea(_ hint: String) async throws -> (CGRect, NSScreen, CGImage)? {
        guard case let .area(rect, screen, image)? = try await SelectionOverlay.pick(.area, hint: hint) else { return nil }
        return (rect, screen, image)
    }

    static func area() {
        perform {
            guard let (rect, screen, image) = try await pickArea("드래그해서 캡처할 영역을 고르세요") else { return }
            UserDefaults.standard.set(NSStringFromRect(rect), forKey: Pref.lastArea)
            deliver(image, scale: screen.backingScaleFactor)
        }
    }
    /// 영역을 놓고 크기, 비율, 타이머를 맞춘 뒤 할 일을 고른다.
    static func adjust() {
        if Countdown.cancel() { HUD.show("타이머를 취소했습니다"); return }
        perform {
            let last = UserDefaults.standard.string(forKey: Pref.lastArea).map(NSRectFromString)
            guard case let .adjusted(action, rect, screen, image, delay)? =
                    try await SelectionOverlay.pick(.adjust, hint: "드래그해서 영역을 고른 뒤 크기를 맞추세요", initial: last) else { return }
            if action == .record, Recorder.current != nil { HUD.show("이미 녹화 중입니다"); return }
            if action == .scroll, ScrollCapture.isRunning { HUD.show("이미 스크롤 캡처 중입니다"); return }
            UserDefaults.standard.set(NSStringFromRect(rect), forKey: Pref.lastArea)
            if delay > 0, !(await Countdown.run(delay, over: rect)) { return }
            // 타이머를 쓰면 고를 때가 아니라 끝난 순간의 화면을 찍는다.
            func shot() async throws -> CGImage { delay > 0 ? try await Capture.image(of: screen, rect: rect) : image }
            switch action {
            case .capture: deliver(try await shot(), scale: screen.backingScaleFactor)
            case .record: await Recorder.start(rect, on: screen)
            case .scroll: ScrollCapture.start(rect, on: screen)
            case .text: await OCR.copyText(from: try await shot())
            }
        }
    }
    static func previousArea() {
        guard let s = UserDefaults.standard.string(forKey: Pref.lastArea) else { area(); return }
        let rect = NSRectFromString(s)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(rect) }) else { area(); return }
        perform { deliver(try await Capture.image(of: screen, rect: rect), scale: screen.backingScaleFactor) }
    }
    static func window() {
        perform {
            guard case let .window(id, screen)? = try await SelectionOverlay.pick(.window, hint: "캡처할 창을 클릭하세요") else { return }
            deliver(try await Capture.image(ofWindow: id, scale: screen.backingScaleFactor), scale: screen.backingScaleFactor)
        }
    }
    static func fullscreen() {
        perform {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
            deliver(try await Capture.image(of: screen), scale: screen.backingScaleFactor)
        }
    }
    static func scrolling() {
        if ScrollCapture.isRunning { ScrollCapture.stop(); return }
        perform {
            guard let (rect, screen, _) = try await pickArea("스크롤되는 영역을 고르세요") else { return }
            ScrollCapture.start(rect, on: screen)
        }
    }
    static func text() {
        perform {
            guard let (_, _, image) = try await pickArea("텍스트를 읽을 영역을 고르세요") else { return }
            await OCR.copyText(from: image)
        }
    }
    static func record() {
        if let r = Recorder.current { Task { await r.stop() }; return }
        perform {
            guard let (rect, screen, _) = try await pickArea("녹화할 영역을 고르세요") else { return }
            await Recorder.start(rect, on: screen)
        }
    }
    static func recordScreen() {
        if let r = Recorder.current { Task { await r.stop() }; return }
        perform {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
            await Recorder.start(screen.frame, on: screen)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private struct Command { let title: String, url: String, key: Int?, label: String; let run: () -> Void }
    private var busyKeys: Set<Int> = []

    private lazy var commands: [Command] = [
        Command(title: "영역 캡처", url: "capture-area", key: kVK_ANSI_4, label: "4", run: Actions.area),
        Command(title: "영역 조절해서 캡처", url: "capture-adjust", key: kVK_ANSI_1, label: "1", run: Actions.adjust),
        Command(title: "이전 영역 다시 캡처", url: "capture-previous-area", key: kVK_ANSI_8, label: "8", run: Actions.previousArea),
        Command(title: "창 캡처", url: "capture-window", key: kVK_ANSI_7, label: "7", run: Actions.window),
        Command(title: "전체 화면 캡처", url: "capture-fullscreen", key: kVK_ANSI_3, label: "3", run: Actions.fullscreen),
        Command(title: "스크롤 캡처", url: "scrolling-capture", key: kVK_ANSI_6, label: "6", run: Actions.scrolling),
        Command(title: "텍스트 복사(OCR)", url: "capture-text", key: kVK_ANSI_2, label: "2", run: Actions.text),
        Command(title: "영역 녹화", url: "record-area", key: kVK_ANSI_5, label: "5", run: Actions.record),
        Command(title: "전체 화면 녹화", url: "record-screen", key: nil, label: "", run: Actions.recordScreen),
        Command(title: "데스크탑 아이콘 숨기기", url: "toggle-desktop-icons", key: kVK_ANSI_9, label: "9", run: DesktopIcons.toggle),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Pref.autoCopy: true, Pref.systemAudio: true, Pref.loupe: true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        Recorder.onChange = { [weak self] in self?.updateIcon() }
        for c in commands { if let key = c.key, !HotKeys.shared.register(key, c.run) { busyKeys.insert(key) } }
        installMainMenu()
    }

    private func updateIcon() {
        let name = Recorder.current == nil ? "camera.viewfinder" : "record.circle.fill"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Softshot")
    }

    /// 편집 창의 텍스트 입력란에서 붙여넣기, 창에서 ⌘W와 ⌘Q가 동작하게 한다.
    private func installMainMenu() {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: "파일"), edit = NSMenu(title: "편집")
        app.addItem(withTitle: "Softshot 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        file.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for m in [app, file, edit] {
            let item = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
            item.submenu = m
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    // MARK: 메뉴

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for (i, c) in commands.enumerated() {
            var title = c.title
            if c.url == "record-area", Recorder.current != nil { title = "녹화 중지" }
            if c.url == "scrolling-capture", ScrollCapture.isRunning { title = "스크롤 캡처 완료" }
            if c.url == "toggle-desktop-icons", DesktopIcons.hidden { title = "데스크탑 아이콘 보이기" }
            let free = c.key.map { !busyKeys.contains($0) } ?? false
            let item = add(menu, title, #selector(runCommand(_:)), key: free ? c.label : "")
            item.keyEquivalentModifierMask = [.control, .shift]
            item.tag = i
            if [4, 6, 8].contains(i) { menu.addItem(.separator()) }
        }
        menu.addItem(.separator())
        let history = NSMenu()
        for url in Library.recent() {
            let item = add(history, url.lastPathComponent, #selector(openHistory(_:)))
            item.representedObject = url
        }
        if history.items.isEmpty { history.addItem(withTitle: "아직 없습니다", action: nil, keyEquivalent: "") }
        history.addItem(.separator())
        add(history, "Finder에서 보기", #selector(revealHistory))
        menu.addItem(withTitle: "캡처 기록", action: nil, keyEquivalent: "").submenu = history
        add(menu, "이미지 열어 편집…", #selector(openImage))
        menu.addItem(.separator())
        toggle(menu, "캡처 후 자동 복사", Pref.autoCopy)
        toggle(menu, "영역 선택에 돋보기 표시", Pref.loupe)
        toggle(menu, "녹화에 컴퓨터 소리 포함", Pref.systemAudio)
        if #available(macOS 15, *) { toggle(menu, "녹화에 마이크 포함", Pref.microphone) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Softshot 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }
    private func toggle(_ menu: NSMenu, _ title: String, _ pref: String) {
        let item = add(menu, title, #selector(togglePref(_:)))
        item.representedObject = pref
        item.state = UserDefaults.standard.bool(forKey: pref) ? .on : .off
    }

    @objc private func runCommand(_ sender: NSMenuItem) {
        let run = commands[sender.tag].run
        // 메뉴가 화면에서 사라진 다음에 찍는다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { run() }
    }
    @objc private func openHistory(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { QuickAccess.shared.show(url) }
    }
    @objc private func revealHistory() { NSWorkspace.shared.open(Library.folder) }
    @objc private func togglePref(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
    }
    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { AnnotateWindow.open(url) }
    }

    // MARK: softshot:// 명령

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL { AnnotateWindow.open(url); continue }
            guard url.scheme == "softshot", let c = commands.first(where: { $0.url == url.host }) else { continue }
            if !UserDefaults.standard.bool(forKey: Pref.urlAllowed) {
                let alert = NSAlert()
                alert.messageText = "다른 앱이 Softshot을 실행하려고 합니다"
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let r = Recorder.current else { return .terminateNow }
        Task { await r.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
