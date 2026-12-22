import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 실제 설정과 전역 단축키를 건드리지 않고 확인한다.
@MainActor
enum SettingsTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "softshot-test-\(getpid())", defaults = UserDefaults(suiteName: suite)!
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

        let sd = UserDefaults(suiteName: "softshot-style-\(getpid())")!
        let fresh = IslandStyle.load(sd)
        sd.set(false, forKey: "notch"); let old = IslandStyle.load(sd)
        sd.set("island", forKey: Pref.islandStyle); let chosen = IslandStyle.load(sd)
        sd.removePersistentDomain(forName: "softshot-style-\(getpid())")
        check("녹화 표시 설정", fresh == .auto && old == .bar && chosen == .island && fresh.usesIsland(notch: true) && !fresh.usesIsland(notch: false)
              && chosen.usesIsland(notch: false) && !old.usesIsland(notch: true), "")

        let kept = UserDefaults.standard.string(forKey: Pref.windowStyle)
        UserDefaults.standard.set(WindowStyle.wallpaper.rawValue, forKey: Pref.windowStyle)
        defer { if let kept { UserDefaults.standard.set(kept, forKey: Pref.windowStyle) } else { UserDefaults.standard.removeObject(forKey: Pref.windowStyle) } }
        for (i, mode) in [(0, "light"), (0, "dark"), (1, "dark"), (2, "dark"), (3, "dark"), (3, "light"), (4, "dark"), (4, "light")] {
            let host = NSHostingView(rootView: SettingsView(shortcuts: again, tab: i))
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 520, height: SettingsView.height), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            w.contentView = host
            w.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(250))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let tone = brightness(rep)
                check("설정 창 \(i) \(mode)", mode == "dark" ? tone < 0.35 : tone > 0.75, String(format: "밝기 %.2f", tone))
                if i == 0 || i == 4, mode == "dark" { check("\(i == 0 ? "일반" : "파일") 설정이 스크롤 없이 다 보임", overflow(host) <= 0, "넘치는 높이 \(overflow(host)), 창 높이 \(SettingsView.height)") }
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("settings-\(i)-\(mode).png"))
            }
            w.close()
        }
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
