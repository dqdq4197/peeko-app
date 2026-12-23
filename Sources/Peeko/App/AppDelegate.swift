import AppKit
import Carbon.HIToolbox

enum Pref {
    static let historySize = "historySize"
    static let permissionIdentity = "permissionIdentity", permissionPending = "permissionPending", permissionNoticed = "permissionNoticed"
    static let autoCopy = "autoCopy", systemAudio = "systemAudio", microphone = "microphone"
    static let urlAllowed = "urlCommandsAllowed", lastArea = "lastArea", loupe = "loupe"
    static let cardSeconds = "cardSeconds", cardSaves = "cardSaves", cardSize = "cardSize", cardFollows = "cardFollows", cardCorner = "cardCorner"
    static let recordCountdown = "recordCountdown", recordClicks = "recordClicks", recordKeys = "recordKeys", recordDim = "recordDim"
    static let microphoneID = "microphoneID", recordBar = "recordBar", lastRecordArea = "lastRecordArea"
    static let lastAreas = "lastAreas", lastRecordAreas = "lastRecordAreas"
    static let namePrefix = "namePrefix", nameApp = "nameApp", nameStamp = "nameStamp", nameNumber = "nameNumber", singleScale = "singleScale"
    static let windowStyle = "windowStyle", windowPadding = "windowPadding", islandStyle = "islandStyle", welcomed = "welcomed", welcomeStep = "welcomeStep"
}

@MainActor
enum Actions {
    static func deliver(_ image: CGImage, scale: CGFloat, copyOnly: Bool = false, framed: Bool = false, app: String? = nil) {
        let (image, scale) = CaptureSize.fit(image, scale: scale)
        if copyOnly {
            do { try Library.copyImage(image, scale: scale); HUD.show("클립보드에 복사했습니다") } catch { HUD.show(error.localizedDescription) }
            return
        }
        let url = Library.newURL("png", app: app)
        do {
            try Library.writePNG(image, to: url, scale: scale, framed: framed)
            if UserDefaults.standard.bool(forKey: Pref.autoCopy) { Library.copyToPasteboard(url) }
            QuickAccess.shared.show(url)
        } catch { HUD.show(error.localizedDescription) }
    }

    /// 긴 그림은 저장이 오래 걸리므로 뒤에서 쓰고 카드만 앞에서 띄운다.
    static func deliverLong(_ image: CGImage, scale: CGFloat) async {
        let url = Library.newURL("png"), single = CaptureSize.single
        do {
            try await Task.detached(priority: .userInitiated) {
                let (image, scale) = CaptureSize.fit(image, scale: scale, single: single)
                try Library.writePNG(image, to: url, scale: scale)
            }.value
            if UserDefaults.standard.bool(forKey: Pref.autoCopy) { Library.copyToPasteboard(url) }
            QuickAccess.shared.show(url)
        } catch { HUD.show(error.localizedDescription) }
    }

    /// 찍고 나서 카드를 거치지 않고 바로 할 일. 이미지는 캡처 기록에도 남는다.
    enum Next: String, CaseIterable {
        case edit, pin, save
        var hint: String {
            switch self {
            case .edit: "편집할 영역을 드래그하거나 창을 클릭하세요"
            case .pin: "화면에 고정할 영역을 드래그하거나 창을 클릭하세요"
            case .save: "데스크탑에 저장할 영역을 드래그하거나 창을 클릭하세요"
            }
        }
    }
    static func area(then next: Next) { perform { _ = try await pick(then: next) } }
    /// 만든 파일을 돌려준다. 취소하면 비어 있다.
    static func pick(then next: Next) async throws -> [URL] {
        switch try await SelectionOverlay.pick(.area, hint: next.hint, takesWindow: true, copies: false, style: next == .save ? .load() : nil) {
        case let .area(rect, screen, image):
            AreaMemory.capture.save(rect, on: screen)
            return try finish(image, scale: screen.backingScaleFactor, next, from: rect)
        case let .window(id, screen):
            let frame = Capture.windowsFrontToBack().first { $0.id == id }?.frame
            // 편집기에는 배경 도구가 있고, 고정할 때는 창이 있던 자리에 꼭 맞아야 하므로 창만 찍는다.
            let style = next == .save ? chosenStyle : .plain
            return try finish(try await Capture.image(ofWindow: id, on: screen, style: style), scale: screen.backingScaleFactor, next, from: frame, framed: style != .plain, app: Capture.owner(of: id))
        default: return []
        }
    }
    private static func finish(_ image: CGImage, scale: CGFloat, _ next: Next, from rect: CGRect?, framed: Bool = false, app: String? = nil) throws -> [URL] {
        // 고정한 이미지는 화면에 다시 보여 주는 것이라 줄이면 흐려진다.
        let (image, scale) = CaptureSize.fit(image, scale: scale, single: next != .pin && CaptureSize.single)
        let url = Library.newURL("png", app: app)
        try Library.writePNG(image, to: url, scale: scale, framed: framed)
        switch next {
        case .edit: AnnotateWindow.open(url)
        case .pin: PinWindow.show(url, over: rect); HUD.show("화면에 고정했습니다. 더블클릭하면 닫힙니다")
        case .save:
            do { let copy = try Library.saveToDesktop(url); HUD.show("데스크탑에 저장했습니다"); return [url, copy] }
            catch { QuickAccess.shared.show(url); throw CaptureError("데스크탑에 저장하지 못해 카드로 남겼습니다.") }
        }
        return [url]
    }

    private static func perform(_ work: @escaping () async throws -> Void) {
        guard Capture.ensurePermission() else { return }
        Task { do { try await work() } catch { HUD.show("캡처 실패: \(error.localizedDescription)") } }
    }

    private static func pickArea(_ hint: String) async throws -> (CGRect, NSScreen, CGImage)? {
        guard case let .area(rect, screen, image)? = try await SelectionOverlay.pick(.area, hint: hint) else { return nil }
        return (rect, screen, image)
    }

    /// 방금 창을 고를 때 정해진 모양. ⇧를 누르고 있었으면 설정과 반대다.
    private static var chosenStyle: WindowStyle { let s = WindowStyle.load(); return SelectionOverlay.swaps ? s.swapped : s }

    /// 영역을 드래그하거나 창을 클릭해 찍는다. 취소하면 false.
    private static func areaOrWindow(_ hint: String) async throws -> Bool {
        let picked = try await SelectionOverlay.pick(.area, hint: hint, takesWindow: true, style: .load()), copy = SelectionOverlay.copies
        switch picked {
        case let .area(rect, screen, image):
            AreaMemory.capture.save(rect, on: screen)
            deliver(image, scale: screen.backingScaleFactor, copyOnly: copy)
        case let .window(id, screen):
            let style = chosenStyle
            deliver(try await Capture.image(ofWindow: id, on: screen, style: style), scale: screen.backingScaleFactor, copyOnly: copy, framed: style != .plain, app: Capture.owner(of: id))
        default: return false
        }
        return true
    }
    static func area() { perform { _ = try await areaOrWindow("드래그해서 영역을 고르거나 창을 클릭하세요") } }
    /// 첫 실행 안내에서 한 장 찍는다. 취소하면 false.
    static func firstArea() async -> Bool { (try? await areaOrWindow("찍고 싶은 곳을 드래그하거나 창을 클릭하세요")) ?? false }
    /// 영역을 놓고 크기, 비율, 타이머를 맞춘 뒤 할 일을 고른다.
    static func adjust() {
        if Countdown.cancel() { HUD.show("타이머를 취소했습니다"); return }
        perform {
            let last = AreaMemory.capture.recallHere()
            guard case let .adjusted(action, rect, screen, image, delay)? =
                    try await SelectionOverlay.pick(.adjust, hint: "드래그하거나 창을 클릭해 영역을 고른 뒤 크기를 맞추세요", initial: last) else { return }
            let copy = SelectionOverlay.copies
            if action == .record || action == .recordGIF, Recorder.current != nil { HUD.show("이미 녹화 중입니다"); return }
            if action == .scroll, ScrollCapture.isRunning { HUD.show("이미 스크롤 캡처 중입니다"); return }
            AreaMemory.capture.save(rect, on: screen)
            if delay > 0, !(await Countdown.run(delay, over: rect)) { return }
            // 타이머를 쓰면 고를 때가 아니라 끝난 순간의 화면을 찍는다.
            func shot() async throws -> CGImage { delay > 0 ? try await Capture.image(of: screen, rect: rect) : image }
            switch action {
            case .capture: deliver(try await shot(), scale: screen.backingScaleFactor, copyOnly: copy)
            case .record, .recordGIF:
                // 이미 타이머를 기다렸으면 카운트다운을 또 하지 않는다.
                var options = RecordOptions.current
                if delay > 0 { options.countdown = 0 }
                await Recorder.start(rect, on: screen, options: options)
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
            guard case let .window(id, screen)? = try await SelectionOverlay.pick(.window, hint: "캡처할 창을 클릭하세요", style: .load()) else { return }
            let copy = SelectionOverlay.copies
            let style = chosenStyle
            deliver(try await Capture.image(ofWindow: id, on: screen, style: style), scale: screen.backingScaleFactor, copyOnly: copy, framed: style != .plain, app: Capture.owner(of: id))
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
            guard let (rect, screen, _) = try await pickArea("스크롤되는 영역을 드래그하거나 창을 클릭하세요") else { return }
            ScrollCapture.start(rect, on: screen)
        }
    }
    static func text(breaks: Bool = true) {
        perform {
            guard let (_, _, image) = try await pickArea("텍스트를 읽을 영역을 드래그하거나 창을 클릭하세요") else { return }
            await OCR.copyText(from: image, breaks: breaks)
        }
    }
    static func record() {
        if let r = Recorder.current { Task { await r.stop() }; return }
        perform {
            guard UserDefaults.standard.bool(forKey: Pref.recordBar) else {
                if let (rect, screen, _) = try await pickArea("녹화할 영역을 드래그하거나 창을 클릭하세요") { await Recorder.start(rect, on: screen) }
                return
            }
            try await recordPicked(initial: AreaMemory.record.recallHere()) { AreaMemory.record.save($0, on: $1) }
        }
    }
    /// 영역과 설정을 고르고 녹화한다. 카운트다운에서 취소하면 고른 영역 그대로 다시 고르는 화면으로 돌아간다.
    static func recordPicked(initial: CGRect?, options current: () -> RecordOptions = { .current }, url: URL? = nil,
                             picked: (CGRect, NSScreen) -> Void = { _, _ in }) async throws {
        var area = initial, resume = false
        while case let .adjusted(action, rect, screen, _, _)? =
                try await SelectionOverlay.pick(.record, hint: "녹화할 영역을 드래그하거나 창을 클릭하세요", initial: area, resume: resume) {
            picked(rect, screen)
            var options = current()
            options.gif = action == .recordGIF
            if await Recorder.start(rect, on: screen, options: options, url: url, returning: true) { return }
            area = rect; resume = true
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
    private struct Command { let title: String, url: String, key: Int?; var next: String? = nil; let run: () -> Void }

    private lazy var commands: [Command] = [
        Command(title: "영역 캡처", url: "capture-area", key: kVK_ANSI_4, run: { Actions.area() }),
        Command(title: "영역 캡처하고 편집", url: "capture-area-edit", key: kVK_ANSI_E, next: "편집", run: { Actions.area(then: .edit) }),
        Command(title: "영역 캡처하고 화면에 고정", url: "capture-area-pin", key: kVK_ANSI_P, next: "화면에 고정", run: { Actions.area(then: .pin) }),
        Command(title: "영역 캡처하고 데스크탑에 저장", url: "capture-area-save", key: kVK_ANSI_S, next: "데스크탑에 저장", run: { Actions.area(then: .save) }),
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 설정과 보관함을 읽기 전에 옛 이름의 자료부터 이어받는다.
        if !CommandLine.arguments.contains(where: { $0.hasSuffix("-test") }), !Handover.atLaunch() { exit(0) }
        UserDefaults.standard.register(defaults: [Pref.autoCopy: true, Pref.systemAudio: true, Pref.loupe: true,
                                                 Pref.recordCountdown: 3, Pref.recordClicks: true, Pref.recordDim: true, Pref.recordBar: true, Pref.cardFollows: true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        Recorder.onChange = { [weak self] in self?.updateIcon() }
        Shortcuts.shared.load(commands.map { c in .init(id: c.url, title: c.title, standard: c.key.map { KeyCombo($0) }, run: c.run) })
        installMainMenu()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--record-test"), i + 1 < args.count {
            Task { await RecordTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--scroll-test"), i + 1 < args.count {
            Task { await ScrollTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--next-test"), i + 1 < args.count {
            Task { await SelectionTest.next(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--pin-test"), i + 1 < args.count {
            Task { await PinTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--ocr-test"), i + 1 < args.count {
            Task { await OCRTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--window-test"), i + 1 < args.count {
            Task { await WindowStyleTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--settings-test"), i + 1 < args.count {
            Task { await SettingsTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--history-test"), i + 1 < args.count {
            Task { await HistoryTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--rescue-test"), i + 1 < args.count {
            Task { await RescueTest.record(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)) }
        }
        if let i = args.firstIndex(of: "--notch-test"), i + 1 < args.count {
            Task { await IslandTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--editor-test"), i + 1 < args.count {
            Task { await EditorTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--move-test"), i + 1 < args.count {
            Task { await MoveTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--bar-test"), i + 2 < args.count {
            Task { await TitleBarTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--menu-test"), i + 1 < args.count {
            Task { await MenuIcon.look(menu, dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--privacy-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            Task { await PrivacyTest.run(dir: dir) { print("\($1 ? "PASS" : "FAIL")  \($0)  \($2)") }; exit(0) }
        }
        // 손으로 눌러 볼 때 쓴다. 옛 자료와 보관함은 건드리지 않고 폴더 안의 이미지를 카드로 띄운 채 켜 둔다.
        if let i = args.firstIndex(of: "--hands-test"), i + 1 < args.count {
            let files = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: args[i + 1], isDirectory: true), includingPropertiesForKeys: nil)) ?? []
            files.filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }.forEach { QuickAccess.shared.show($0) }
            Shelf.folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        }
        if let i = args.firstIndex(of: "--card-test"), i + 1 < args.count {
            Task { let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true); await CardTest.look(dir: dir); await CardTest.screens(dir: dir); exit(0) }
        }
        if !args.contains(where: { $0.hasSuffix("-test") }) {
            WelcomeWindow.showIfNew(); Rescue.atLaunch()
            // 시작 안내에는 권한 단계가 따로 있다.
            if UserDefaults.standard.bool(forKey: Pref.welcomed) { PermissionWindow.atLaunch() }
        }
    }

    private func updateIcon() {
        let name = Recorder.current == nil ? "camera.viewfinder" : "record.circle.fill"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Peeko")
    }

    /// 편집 창의 텍스트 입력란에서 붙여넣기, 창에서 ⌘W와 ⌘Q가 동작하게 한다.
    private func installMainMenu() {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: "파일"), edit = NSMenu(title: "편집")
        app.addItem(withTitle: "Peeko 정보", action: #selector(openAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "설정…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Peeko 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        // 찍고 바로 할 일은 한 줄로 접어 둔다.
        let quick = NSMenu()
        for (i, c) in commands.enumerated() {
            if c.url == "toggle-pins" { addPins(to: menu, tag: i); continue }
            var title = c.title, icon = c.url
            if c.url == "record-area", Recorder.current != nil { title = "녹화 중지"; icon = "stop" }
            if c.url == "scrolling-capture", ScrollCapture.isRunning { title = "스크롤 캡처 완료"; icon = "scrolling-done" }
            if c.url == "toggle-desktop-icons", DesktopIcons.hidden { title = "데스크탑 아이콘 보이기"; icon = "show-desktop-icons" }
            let combo = Shortcuts.shared.blocked.contains(c.url) ? nil : Shortcuts.shared.combos[c.url]
            if c.next != nil, quick.items.isEmpty {
                let parent = add(menu, "영역 캡처하고 바로", #selector(runCommand(_:)), icon: "capture-area-next")
                parent.action = nil
                parent.submenu = quick
            }
            if c.url == "edit-clipboard" {   // 파일 열기와 한 묶음이다.
                menu.addItem(.separator())
                add(menu, "파일 열어 편집…", #selector(openImage), icon: "open-image")
            }
            let item = add(c.next == nil ? menu : quick, c.next ?? title, #selector(runCommand(_:)), key: combo?.menuKey ?? "", icon: icon)
            item.keyEquivalentModifierMask = combo?.modifiers ?? []
            item.tag = i
            if c.url == "edit-clipboard", !ClipboardImage.available() { item.action = nil }
            if ["capture-fullscreen", "capture-text-line", "record-screen"].contains(c.url) { menu.addItem(.separator()) }
        }
        menu.addItem(.separator())
        add(menu, "설정…", #selector(openSettings), key: ",", icon: "settings")
        add(menu, "Peeko 정보", #selector(openAbout), icon: "about")
        menu.addItem(withTitle: "Peeko 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    /// 고정한 이미지가 있을 때만 나온다.
    private func addPins(to menu: NSMenu, tag: Int) {
        guard PinWindow.count > 0 else { return }
        let sub = NSMenu(), parent = add(menu, "고정 이미지 \(PinWindow.count)개", #selector(runCommand(_:)), icon: "pins")
        parent.action = nil
        parent.submenu = sub
        let id = commands[tag].url, combo = Shortcuts.shared.blocked.contains(id) ? nil : Shortcuts.shared.combos[id]
        let hide = add(sub, PinWindow.allHidden ? "모두 보이기" : "모두 숨기기", #selector(runCommand(_:)), key: combo?.menuKey ?? "", icon: PinWindow.allHidden ? "show-desktop-icons" : "toggle-desktop-icons")
        hide.keyEquivalentModifierMask = combo?.modifiers ?? []
        hide.tag = tag
        let through = BlockItem(PinWindow.allThrough ? "클릭 통과 끄기" : "모두 클릭 통과") { PinWindow.setThrough(!PinWindow.allThrough) }
        through.image = MenuIcon.image(PinWindow.allThrough ? "pin-unlock" : "pin-lock")
        sub.addItem(through)
        sub.addItem(.separator())
        let close = BlockItem("모두 고정 해제") { PinWindow.closeAll() }
        close.image = MenuIcon.image("pin-close")
        sub.addItem(close)
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", icon: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = MenuIcon.image(icon)
        menu.addItem(item)
        return item
    }
    @objc private func runCommand(_ sender: NSMenuItem) {
        let run = commands[sender.tag].run
        // 메뉴가 화면에서 사라진 다음에 찍는다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { run() }
    }
    @objc private func openAbout() { AboutWindow.show() }
    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image] + Project.types + MovieEditor.types
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { edit(url) }
    }
    private func edit(_ url: URL) { if MovieEditor.canOpen(url) { MovieEditor.open(url) } else { AnnotateWindow.open(url) } }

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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WelcomeWindow.quitting = true
        guard let r = Recorder.current else { return .terminateNow }
        Task { await r.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
