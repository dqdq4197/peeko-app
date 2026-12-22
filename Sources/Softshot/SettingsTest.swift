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
    }
}
