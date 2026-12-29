import AppKit

/// 메뉴 막대의 메뉴와, 창이 떠 있을 때의 기본 메뉴.
extension AppDelegate: NSMenuDelegate {
    /// 편집 창의 텍스트 입력란에서 붙여넣기, 창에서 ⌘W와 ⌘Q가 동작하게 한다.
    func installMainMenu() {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: "파일"), edit = NSMenu(title: "편집")
        app.addItem(withTitle: "Peeko 정보", action: #selector(openAbout), keyEquivalent: "").target = self
        if Updates.ready { app.addItem(withTitle: "업데이트 확인…", action: #selector(checkUpdates), keyEquivalent: "").target = self }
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
        // 기다리는 동안에는 누를 것이 없다. 무엇을 기다리는지만 보인다.
        if Updates.ready, let what = Updates.shared.pending { add(menu, Updates.promise(what), #selector(checkUpdates), icon: "update").action = nil }
        else if Updates.ready { add(menu, Updates.shared.found.map { "새 버전 \($0) 설치…" } ?? "업데이트 확인…", #selector(checkUpdates), icon: "update") }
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
        Moment.after(0.2) { run() }
    }
    @objc private func openAbout() { AboutWindow.show() }
    @objc private func checkUpdates() { Updates.shared.check() }
    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image] + Project.types + MovieEditor.types
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { edit(panel.urls) }
    }
    /// Finder에서 많은 파일을 골라 열어도 창이 끝없이 뜨지 않게 한다.
    static let most = 10
    func edit(_ urls: [URL]) {
        urls.prefix(Self.most).forEach(edit)
        if urls.count > Self.most { HUD.show("한 번에 \(Self.most)개까지 엽니다. \(urls.count - Self.most)개는 열지 않았습니다") }
    }
    func edit(_ url: URL) { if MovieEditor.canOpen(url) { MovieEditor.open(url) } else { AnnotateWindow.open(url) } }
}
