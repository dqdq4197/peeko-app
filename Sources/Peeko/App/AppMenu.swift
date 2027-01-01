import AppKit

/// 메뉴 막대의 메뉴와, 창이 떠 있을 때의 기본 메뉴.
extension AppDelegate: NSMenuDelegate, NSMenuItemValidation {
    /// 화면 위 메뉴. 창이 떠 있을 때만 보인다. 눌러야 할 단축키를 여기에서 찾을 수 있게 한다.
    func installMainMenu() {
        let (main, windows, help) = mainMenu()
        NSApp.mainMenu = main; NSApp.windowsMenu = windows; NSApp.helpMenu = help
    }
    func mainMenu() -> (main: NSMenu, windows: NSMenu, help: NSMenu) {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: L("파일")), edit = NSMenu(title: L("편집")), view = NSMenu(title: L("보기")), windows = NSMenu(title: L("윈도우")), help = NSMenu(title: L("도움말"))
        func mine(_ m: NSMenu, _ title: String, _ s: Selector, _ key: String = "") { m.addItem(withTitle: title, action: s, keyEquivalent: key).target = self }
        func act(_ m: NSMenu, _ a: MenuAct) {
            let i = m.addItem(withTitle: a.title, action: #selector(runAct(_:)), keyEquivalent: a.key)
            i.target = self; i.keyEquivalentModifierMask = a.flags; i.representedObject = a.rawValue
        }
        /// 앞에 있는 창이나 글 칸이 스스로 받는다.
        func system(_ m: NSMenu, _ title: String, _ s: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) {
            m.addItem(withTitle: title, action: s, keyEquivalent: key).keyEquivalentModifierMask = flags
        }
        mine(app, L("Peeko 정보"), #selector(openAbout))
        if Updates.ready { mine(app, L("업데이트 확인…"), #selector(checkUpdates)) }
        app.addItem(.separator()); mine(app, L("설정…"), #selector(openSettings), ",")
        app.addItem(.separator())
        system(app, L("Peeko 가리기"), #selector(NSApplication.hide(_:)), "h")
        system(app, L("기타 가리기"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        system(app, L("모두 보기"), #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator()); system(app, L("Peeko 종료"), #selector(NSApplication.terminate(_:)), "q")

        mine(file, L("열기…"), #selector(openImage), "o")
        file.addItem(withTitle: L("최근에 연 파일"), action: nil, keyEquivalent: "").submenu = recent.make()
        mine(file, L("클립보드 이미지 편집"), #selector(editClipboard), "n")
        file.addItem(.separator()); system(file, L("닫기"), #selector(NSWindow.performClose(_:)), "w")
        [.save, .saveAs, .saveWork].forEach { act(file, $0) }
        file.addItem(.separator()); act(file, .turn)
        file.addItem(.separator()); act(file, .print)

        act(edit, .undo); act(edit, .redo)
        edit.addItem(.separator()); system(edit, L("오려두기"), #selector(NSText.cut(_:)), "x")
        act(edit, .copy); act(edit, .paste); system(edit, L("전체 선택"), #selector(NSText.selectAll(_:)), "a")

        [.larger, .smaller, .whole, .real].forEach { act(view, $0) }
        view.addItem(.separator()); system(view, L("전체 화면"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        system(windows, L("최소화"), #selector(NSWindow.performMiniaturize(_:)), "m")
        system(windows, L("확대/축소"), #selector(NSWindow.performZoom(_:)))
        windows.addItem(.separator()); system(windows, L("모두 앞으로 가져오기"), #selector(NSApplication.arrangeInFront(_:)))
        mine(help, L("Peeko 사용 설명서"), #selector(openGuide))
        for m in [app, file, edit, view, windows, help] {
            let item = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
            item.submenu = m
            main.addItem(item)
        }
        return (main, windows, help)
    }
    @objc private func runAct(_ sender: NSMenuItem) {
        guard let a = (sender.representedObject as? String).flatMap(MenuAct.init) else { return }
        Desks.job(a, in: NSApp.keyWindow)?()
    }
    @objc private func editClipboard() { ClipboardImage.edit() }
    @objc private func openGuide() { NSWorkspace.shared.open(AboutInfo.home.appendingPathComponent(Locale.words.language.languageCode == .korean ? "blob/main/GUIDE.md" : "blob/main/GUIDE.en.md")) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let a = (item.representedObject as? String).flatMap(MenuAct.init) { item.title = Desks.of(NSApp.keyWindow)?.name(a) ?? a.title; return Desks.job(a, in: NSApp.keyWindow) != nil }
        if item.action == #selector(editClipboard) { return ClipboardImage.available() && NSApp.modalWindow == nil }
        return item.action != #selector(openImage) || NSApp.modalWindow == nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // 찍고 바로 할 일은 한 줄로 접어 둔다.
        let quick = NSMenu()
        for (i, c) in commands.enumerated() {
            if c.url == "toggle-pins" { addPins(to: menu, tag: i); continue }
            var title = c.title, icon = c.url
            if c.url == "record-area", Recorder.current != nil { title = L("녹화 중지"); icon = "stop" }
            if c.url == "scrolling-capture", ScrollCapture.isRunning { title = L("스크롤 캡처 완료"); icon = "scrolling-done" }
            if c.url == "toggle-desktop-icons", DesktopIcons.hidden { title = L("데스크탑 아이콘 보이기"); icon = "show-desktop-icons" }
            let combo = Shortcuts.shared.blocked.contains(c.url) ? nil : Shortcuts.shared.combos[c.url]
            if c.next != nil, quick.items.isEmpty {
                let parent = add(menu, L("영역 캡처하고 바로"), #selector(runCommand(_:)), icon: "capture-area-next")
                parent.action = nil
                parent.submenu = quick
            }
            if c.url == "edit-clipboard" {   // 파일 열기와 한 묶음이다.
                menu.addItem(.separator())
                add(menu, L("파일 열어 편집…"), #selector(openImage), icon: "open-image")
                if !OpenedFiles.files.isEmpty {
                    let parent = add(menu, L("최근에 연 파일"), #selector(openImage), icon: "recent")
                    parent.action = nil; parent.submenu = recent.make()
                }
            }
            let item = add(c.next == nil ? menu : quick, c.next ?? title, #selector(runCommand(_:)), key: combo?.menuKey ?? "", icon: icon)
            item.keyEquivalentModifierMask = combo?.modifiers ?? []
            item.tag = i
            if c.url == "edit-clipboard", !ClipboardImage.available() { item.action = nil }
            if ["capture-fullscreen", "capture-text-line", "record-screen"].contains(c.url) { menu.addItem(.separator()) }
        }
        menu.addItem(.separator())
        add(menu, L("설정…"), #selector(openSettings), key: ",", icon: "settings")
        add(menu, L("Peeko 정보"), #selector(openAbout), icon: "about")
        // 기다리는 동안에는 누를 것이 없다. 무엇을 기다리는지만 보인다.
        if Updates.ready, let what = Updates.shared.pending { add(menu, what, #selector(checkUpdates), icon: "update").action = nil }
        else if Updates.ready { add(menu, Updates.shared.found.map { L("새 버전 \($0) 설치…") } ?? L("업데이트 확인…"), #selector(checkUpdates), icon: "update") }
        menu.addItem(withTitle: L("Peeko 종료"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    /// 고정한 이미지가 있을 때만 나온다.
    private func addPins(to menu: NSMenu, tag: Int) {
        guard PinWindow.count > 0 else { return }
        let sub = NSMenu(), parent = add(menu, L("고정 이미지 \(PinWindow.count)개"), #selector(runCommand(_:)), icon: "pins")
        parent.action = nil
        parent.submenu = sub
        let id = commands[tag].url, combo = Shortcuts.shared.blocked.contains(id) ? nil : Shortcuts.shared.combos[id]
        let hide = add(sub, PinWindow.allHidden ? L("모두 보이기") : L("모두 숨기기"), #selector(runCommand(_:)), key: combo?.menuKey ?? "", icon: PinWindow.allHidden ? "show-desktop-icons" : "toggle-desktop-icons")
        hide.keyEquivalentModifierMask = combo?.modifiers ?? []
        hide.tag = tag
        let through = BlockItem(PinWindow.allThrough ? L("클릭 통과 끄기") : L("모두 클릭 통과")) { PinWindow.setThrough(!PinWindow.allThrough) }
        through.image = MenuIcon.image(PinWindow.allThrough ? "pin-unlock" : "pin-lock")
        sub.addItem(through)
        sub.addItem(.separator())
        let close = BlockItem(L("모두 고정 해제")) { PinWindow.closeAll() }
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
        Moment.after(0.2) { run() }
    }
    @objc private func openAbout() { AboutWindow.show() }
    @objc private func checkUpdates() { Updates.shared.check() }
    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, Project.type] + MovieEditor.types
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { edit(panel.urls) }
    }
    /// Finder에서 많은 파일을 골라 열어도 창이 끝없이 뜨지 않게 한다.
    static let most = 10
    func edit(_ urls: [URL]) {
        urls.prefix(Self.most).forEach(edit)
        if urls.count > Self.most { HUD.show(L("한 번에 \(Self.most)개까지 엽니다. \(urls.count - Self.most)개는 열지 않았습니다")) }
    }
    func edit(_ url: URL) {
        if MovieEditor.canOpen(url) { MovieEditor.open(url) { OpenedFiles.note(url) } } else if AnnotateWindow.open(url) { OpenedFiles.note(url) }
    }
}
