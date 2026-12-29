@testable import PeekoCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 실제 설정과 전역 단축키를 건드리지 않고 확인한다.
@MainActor
enum SettingsTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-test-\(getpid())".box, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var live: [KeyCombo] = [], taken: KeyCombo?
        func store() -> Shortcuts {
            Shortcuts(defaults: defaults, register: { c, _ in if c == taken { return false }; live.append(c); return true }, removeAll: { live = [] })
        }
        let entries: [Shortcuts.Entry] = [.init(id: "a", title: "영역 캡처", standard: KeyCombo(kVK_ANSI_4)) {},
                                          .init(id: "b", title: "창 캡처", standard: KeyCombo(kVK_ANSI_7)) {},
                                          .init(id: "c", title: "전체 화면 녹화", standard: nil) {}]
        let s = store()
        s.load(entries)
        check("단축키 표시", s.combos["a"]?.title == "⌃⇧4" && KeyCombo(kVK_F5, []).title == "F5" && KeyCombo(kVK_ANSI_K, [.command, .option]).title == "⌥⌘K",
              s.combos["a"]?.title ?? "")
        check("겹치거나 위험한 단축키 거부", s.set("b", KeyCombo(kVK_ANSI_4)) == .usedBy("영역 캡처") && s.set("b", KeyCombo(kVK_ANSI_K, .shift)) == .needsModifier
              && s.combos["b"] == KeyCombo(kVK_ANSI_7), "")
        let mine = KeyCombo(kVK_ANSI_K, [.command, .option])
        _ = s.set("a", mine); _ = s.set("b", nil)
        let again = store()
        again.load(entries)
        check("단축키 저장", again.combos["a"] == mine && again.combos["b"] == nil && live == [mine], "")
        taken = mine
        again.apply()
        check("다른 앱이 쓰는 단축키 표시", again.blocked == ["a"], "")
        taken = nil

        let r = KeyRecorder()
        func press(_ code: Int, _ f: NSEvent.ModifierFlags) {
            r.take(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(code))!)
        }
        r.toggle("c", again)
        let quiet = live.isEmpty
        press(kVK_ANSI_X, []); let warned = r.message != nil && r.target == "c"
        press(kVK_ANSI_X, [.control, .option])
        check("키 입력으로 변경", quiet && warned && r.target == nil && again.combos["c"] == KeyCombo(kVK_ANSI_X, [.control, .option]) && live.count == 2, "")
        r.toggle("c", again); press(kVK_Escape, [])
        check("Esc로 취소", r.target == nil && again.combos["c"] != nil, "")
        again.reset()
        check("기본값 복원", again.combos == ["a": KeyCombo(kVK_ANSI_4), "b": KeyCombo(kVK_ANSI_7)], "")

        // 모양: 고르면 창은 바뀌고, 화면 위의 카드는 Mac의 모양을 따른다.
        let mac = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), other = mac == .darkAqua ? Look.light : .dark
        let probe = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 60, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        probe.isReleasedWhenClosed = false; probe.orderFrontRegardless()
        other.apply(); let turned = probe.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), card = Look.desktop.bestMatch(from: [.aqua, .darkAqua])
        Look.system.apply(); let back = probe.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]); probe.close()
        check("고른 모양은 창에만", turned != mac && card == mac && back == mac && NSApp.appearance == nil, "\(mac?.rawValue ?? "") → \(turned?.rawValue ?? "")")

        var t = AutoClose(limit: 5), off = AutoClose(limit: 0)
        var early = false
        for _ in 0..<8 { early = t.advance(0.5, inUse: false) || early }
        early = t.advance(0.5, inUse: true) || early          // 마우스를 올리면 처음부터
        for _ in 0..<9 { early = t.advance(0.5, inUse: false) || early }
        let onTime = t.advance(0.5, inUse: false)
        check("카드 자동 닫기 시간", !early && onTime && !off.advance(999, inUse: false), "")
        var cards = ClosedCards()
        let u = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        [u[0], u[1], u[0], u[2]].forEach { cards.push($0) }
        let popped = [cards.pop { $0 != u[2] }, cards.pop { _ in true }, cards.pop { _ in true }]
        let icons = MenuIcon.names.keys.map { ($0, MenuIcon.image($0)) }
        check("메뉴 아이콘", icons.allSatisfy { $0.1?.size == CGSize(width: 20, height: 16) && $0.1?.isTemplate == true }, icons.filter { $0.1 == nil }.map(\.0).joined(separator: ", "))
        check("닫은 카드 복원 순서", popped == [u[0], u[1], nil], "")

        let sd = UserDefaults(suiteName: "peeko-style-\(getpid())".box)!
        let fresh = IslandStyle.load(sd)
        sd.set(false, forKey: "notch"); let old = IslandStyle.load(sd)
        sd.set("island", forKey: Pref.islandStyle); let chosen = IslandStyle.load(sd)
        sd.removePersistentDomain(forName: "peeko-style-\(getpid())".box)
        check("녹화 표시 설정", fresh == .auto && old == .bar && chosen == .island && fresh.usesIsland(notch: true) && !fresh.usesIsland(notch: false)
              && chosen.usesIsland(notch: false) && !old.usesIsland(notch: true), "")

        let kept = UserDefaults.standard.string(forKey: Pref.windowStyle)
        UserDefaults.standard.set(WindowStyle.wallpaper.rawValue, forKey: Pref.windowStyle)
        defer { if let kept { UserDefaults.standard.set(kept, forKey: Pref.windowStyle) } else { UserDefaults.standard.removeObject(forKey: Pref.windowStyle) } }
        let groups = ["capture-area", "capture-window", "scrolling-capture", "capture-text", "capture-text-line", "record-area", "record-screen", "toggle-pins", "edit-clipboard", "restore-last-capture"].map { Shortcuts.group($0) }
        check("단축키 묶음", groups == [.capture, .capture, .capture, .text, .text, .record, .record, .other, .other, .other], "")
        let many = store()
        many.load([("capture-area", "영역 캡처", kVK_ANSI_4), ("capture-area-edit", "영역 캡처하고 편집", kVK_ANSI_E), ("capture-window", "창 캡처", kVK_ANSI_7), ("capture-fullscreen", "전체 화면 캡처", kVK_ANSI_3),
                   ("capture-text", "텍스트 복사(OCR)", kVK_ANSI_2), ("record-area", "영역 녹화", kVK_ANSI_5), ("toggle-pins", "고정 이미지 숨기기/보이기", kVK_ANSI_H)].map { .init(id: $0.0, title: $0.1, standard: KeyCombo($0.2)) {} })
        let room = CGSize(width: 1440, height: 800)
        check("설정 메뉴의 묶음", SettingsPane.groups.flatMap(\.panes) == SettingsPane.allCases, "")
        let sizes = [nil, "{800, 700}", "{2000, 3000}", "{10, 10}", "엉뚱한 값"].map { SettingsWindow.size($0, room: room) }
        check("설정 창 크기 기억", sizes == [SettingsView.size, CGSize(width: 800, height: 700), CGSize(width: 900, height: 800), SettingsWindow.least, SettingsView.size], "\(sizes)")
        for (i, mode) in SettingsPane.allCases.flatMap({ [($0, "dark"), ($0, "light")] }) {
            let host = NSHostingView(rootView: SettingsView(shortcuts: many, pane: i))
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: SettingsView.size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            host.sizingOptions = []
            w.contentView = host
            w.orderFrontRegardless()
            await Moment.pass(250)
            if let rep = EditorTest.sharp(host) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let tone = brightness(rep)
                check("설정 창 \(i.title) \(mode)", mode == "dark" ? tone < 0.35 : tone > 0.75, String(format: "밝기 %.2f", tone))
                let over = overflow(host)
                if mode == "dark" { check("\(i.title) 설정 높이", i == .record || i == .file || i == .keys || over <= 0, "넘치는 높이 \(over)") }
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("settings-\(i)-\(mode).png"))
            }
            w.close()
        }
    }

    /// 실제 설정 창을 띄워 왼쪽 메뉴를 눌러 보고, 화살표 키로도 옮긴다. 설정 값은 바꾸지 않는다.
    static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String = "") { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        func wait(_ ms: Int) async { await Moment.pass(ms) }
        let kept = UserDefaults.standard.string(forKey: SettingsWindow.sizeKey)
        UserDefaults.standard.removeObject(forKey: SettingsWindow.sizeKey)
        defer { if let kept { UserDefaults.standard.set(kept, forKey: SettingsWindow.sizeKey) } else { UserDefaults.standard.removeObject(forKey: SettingsWindow.sizeKey) } }
        SettingsWindow.show(); await wait(700)
        guard let w = NSApp.windows.first(where: { $0.title == "Peeko 설정" }) else { return }
        func table(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(table).first }
        guard let t = table(w.contentView!) else { return }
        // 묶음 이름도 한 줄을 차지한다.
        func row(_ p: SettingsPane) -> Int { var n = 0; for g in SettingsPane.groups { n += 1; for q in g.panes { if q == p { return n }; n += 1 } }; return n }
        check("창 크기", w.frame.size == SettingsView.size, "\(w.frame.size)")
        for (i, p) in SettingsPane.allCases.enumerated() {
            let r = t.convert(t.rect(ofRow: row(p)), to: nil)
            for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: k, location: CGPoint(x: r.midX, y: r.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
            await wait(450)
            check("메뉴 누르기: \(p.title)", SettingsWindow.last == p)
            if let shot = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(shot, to: dir.appendingPathComponent("\(i)-\(p.rawValue).png"), scale: 2) }
            // 화면 기록 권한이 없어도 창이 앞에 있을 때의 모습을 남긴다.
            EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("front-\(p.rawValue)-\(w.isKeyWindow).png"))
        }
        let screen = w.screen ?? NSScreen.main!
        Capture.visibleWindows.insert(CGWindowID(w.windowNumber))
        if let shot = try? await Capture.image(of: screen, rect: w.frame.insetBy(dx: -12, dy: -12)) { try? Library.writePNG(shot, to: dir.appendingPathComponent("screen.png"), scale: 2) }
        Capture.visibleWindows.remove(CGWindowID(w.windowNumber))
        for up in [false, true] {
            NSApp.postEvent(NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                            characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}", isARepeat: false, keyCode: 126)!, atStart: false)
        }
        await wait(400)
        check("↑ 키로 옮기기", SettingsWindow.last == .card, SettingsWindow.last.title)
        // 모양: 그림을 눌러 바꾸면 열린 창이 함께 바뀐다.
        let mine = UserDefaults.standard.string(forKey: Pref.look); UserDefaults.standard.removeObject(forKey: Pref.look)
        t.selectRowIndexes([row(.general)], byExtendingSelection: false); await wait(400)
        for l in [Look.dark, .light, .system] {
            let at = CGPoint(x: w.frame.width - 287 + CGFloat(Look.allCases.firstIndex(of: l)!) * 106, y: w.frame.height - 238)
            for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: k, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
            await wait(120); if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(l.rawValue)-mid.png"), scale: 2) }
            await wait(600); if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(l.rawValue).png"), scale: 2) }
            let dark = w.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, mac = Look.desktop.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            check("모양 누르기: \(l.title)", Look.current == l && UserDefaults.standard.string(forKey: Pref.look) == l.rawValue && dark == (l == .system ? mac : l == .dark), "")
        }
        Look.system.apply(fade: false)
        if let mine { UserDefaults.standard.set(mine, forKey: Pref.look) } else { UserDefaults.standard.removeObject(forKey: Pref.look) }
        t.selectRowIndexes([row(.card)], byExtendingSelection: false); await wait(300)
        w.close(); await wait(200)
        SettingsWindow.show(); await wait(500)
        check("다시 열면 보던 곳", SettingsWindow.last == .card)
        // 크기 조절: 가장자리를 끌 수 있고, 너무 작거나 넓어지지 않으며, 다시 열어도 그대로다.
        guard let again = NSApp.windows.first(where: { $0.title == "Peeko 설정" && $0.isVisible }) else { return }
        check("크기 조절 가능", again.styleMask.contains(.resizable) && again.contentMinSize == SettingsWindow.least && again.contentMaxSize.width == SettingsWindow.widest, "\(again.contentMinSize) \(again.contentMaxSize)")
        for (n, s) in [SettingsWindow.least, CGSize(width: SettingsWindow.widest, height: 760)].enumerated() {
            again.setContentSize(s); await wait(350)
            check("바꾼 크기 \(Int(s.width))", again.frame.size == s && again.contentView!.frame.size == s, "\(again.frame.size) \(again.contentView!.frame.size)")
            for p in [SettingsPane.general, .record, .keys] {
                guard let list = table(again.contentView!) else { break }
                list.selectRowIndexes([row(p)], byExtendingSelection: false); await wait(350)
                if let shot = try? await Capture.image(ofWindow: CGWindowID(again.windowNumber), scale: 2) { try? Library.writePNG(shot, to: dir.appendingPathComponent("size-\(n)-\(p.rawValue).png"), scale: 2) }
            }
        }
        again.close(); await wait(200)
        SettingsWindow.show(); await wait(500)
        let third = NSApp.windows.first { $0.title == "Peeko 설정" && $0.isVisible }
        check("다시 열어도 바꾼 크기", third?.frame.size == CGSize(width: SettingsWindow.widest, height: 760), "\(String(describing: third?.frame.size))")
        third?.performZoom(nil); await wait(500)
        check("초록 단추는 화면 높이까지", third.map { $0.frame.width <= SettingsWindow.widest && $0.frame.height > 760 && !$0.styleMask.contains(.fullScreen) } ?? false, "\(String(describing: third?.frame.size))")
        third?.close()
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("settings.txt"), atomically: true, encoding: .utf8)
    }
    /// 스크롤해야 보이는 높이.
    private static func overflow(_ v: NSView) -> CGFloat {
        if let sv = v as? NSScrollView, let d = sv.documentView { return max(0, d.frame.height - sv.contentSize.height) }
        return v.subviews.map(overflow).max() ?? 0
    }
    /// 화면 전체의 평균 밝기. 0은 검정, 1은 흰색이고 비어 있는 곳은 검정으로 치지 않는다.
    static func brightness(_ rep: NSBitmapImageRep) -> CGFloat {
        var sum: CGFloat = 0, n: CGFloat = 0
        for y in stride(from: 2, to: rep.pixelsHigh, by: 23) { for x in stride(from: 2, to: rep.pixelsWide, by: 23) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
            sum += (c.redComponent + c.greenComponent + c.blueComponent) / 3; n += 1
        } }
        return n > 0 ? sum / n : -1
    }
}
