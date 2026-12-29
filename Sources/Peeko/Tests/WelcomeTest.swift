@testable import PeekoCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 이 Mac의 macOS 단축키와 권한은 건드리지 않고, 가짜 설정으로 첫 실행 안내를 확인한다.
@MainActor
enum WelcomeTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-welcome-\(getpid())".box, d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let ids = KeySetup.targets.map(\.system)
        var on = Set(ids), stuck = false, turned: [String] = []
        let system = SystemKeys(uses: { c in KeySetup.targets.contains { $0.combo == c && on.contains($0.system) } },
                                turn: { id, v in turned.append("\(id)\(v ? "+" : "-")"); if v { on.insert(id) } else if !stuck { on.remove(id) } })
        func shortcuts() -> Shortcuts {
            let s = Shortcuts(defaults: d, register: { _, _ in true }, removeAll: {})
            s.load([.init(id: "capture-area", title: "영역 캡처", standard: KeyCombo(kVK_ANSI_4)) {}, .init(id: "capture-fullscreen", title: "전체 화면 캡처", standard: KeyCombo(kVK_ANSI_3)) {},
                    .init(id: "capture-adjust", title: "영역 조절해서 캡처", standard: KeyCombo(kVK_ANSI_1)) {}, .init(id: "record-area", title: "영역 녹화", standard: KeyCombo(kVK_ANSI_5)) {}])
            return s
        }
        func setup(_ s: Shortcuts) -> KeySetup { KeySetup(shortcuts: s, system: system, defaults: d, rivals: { ["CleanShot X"] }) }

        var s = shortcuts(), k = setup(s)
        let mine = KeyCombo(kVK_ANSI_K, [.command, .option])
        _ = s.set("capture-fullscreen", mine)
        let quiet = turned.isEmpty
        k.accept()
        check("수락하면 macOS 단축키를 끄고 지정", quiet && on.isEmpty && k.state == .on && KeySetup.targets.allSatisfy(k.assigned), "\(turned)")
        s = shortcuts(); k = setup(s)
        check("다시 열어도 유지", k.state == .on && KeySetup.targets.allSatisfy(k.assigned), "")
        let later = KeyCombo(kVK_ANSI_J, [.command, .option])
        _ = s.set("capture-adjust", later)
        k.restore()
        check("원래대로", on == Set(ids) && k.state == .off && s.combos["capture-fullscreen"] == mine && s.combos["capture-area"] == KeyCombo(kVK_ANSI_4) && s.combos["capture-adjust"] == later, "")

        // 사용자가 미리 꺼 둔 것은 되돌릴 때 켜지 않고, 다른 명령에 쓰던 키는 빼앗지 않는다.
        s.reset(); on = [28, 184]; turned = []
        _ = s.set("record-area", KeySetup.targets[2].combo)
        k.accept()
        let kept = s.combos["record-area"] == KeySetup.targets[2].combo && s.combos["capture-adjust"] == KeyCombo(kVK_ANSI_1) && on == [184]
        k.restore()
        check("직접 정한 것은 그대로", kept && turned == ["28-", "28+"] && on == [28, 184], "\(turned)")

        // 자동으로 꺼지지 않으면 안내하고, 직접 끄면 이어 간다.
        s.reset(); on = Set(ids); stuck = true
        k.accept()
        let waits = k.state == .manual && s.combos["capture-area"] == KeyCombo(kVK_ANSI_4)
        k.check()
        let still = k.state == .manual
        await shots(k, d, step: 3, "manual", dir)
        on = []
        k.check()
        check("못 끄면 안내하고 직접 끄면 이어 가기", waits && still && k.state == .on && KeySetup.targets.allSatisfy(k.assigned), "")
        stuck = false
        k.restore()

        // 권한 때문에 다시 열려도 이어서 한다.
        var ok = false, asked = 0, took = false
        let m = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: { asked += 1 }, capture: { took })
        let first = m.step == .hello
        m.go(.permission); m.ask()
        let again = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: {}, capture: { true })
        let resumed = again.step == .permission && again.asked
        ok = true
        let back = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: {}, capture: { true })
        m.tick()
        check("권한을 켜고 다시 열면 이어 가기", first && asked == 1 && resumed && back.step == .shot && m.allowed, "")
        m.go(.shot)
        await m.take()
        let returned = m.step == .shot && m.canceled && !m.shot
        took = true
        await m.take()
        check("첫 캡처: 취소하면 머물고, 찍으면 단축키 제안", returned && m.step == .keys && m.shot && !m.canceled && k.state == .off, "")
        m.finished()
        check("끝나면 다시 나오지 않음", d.bool(forKey: Pref.welcomed) && d.object(forKey: Pref.welcomeStep) == nil, "")

        for (i, name) in [(0, "hello"), (1, "permission"), (2, "shot"), (3, "keys")] { await shots(k, d, step: i, name, dir) }
        k.accept()
        await shots(k, d, step: 3, "accepted", dir); await shots(k, d, step: 4, "done", dir); await shots(k, d, step: 4, "done-locked", dir)
        // 찍는 동안 비켰다가 같은 자리로 돌아온다.
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        let home = w.frame
        await WelcomeWindow.leave(w)
        let gone = !w.isVisible
        WelcomeWindow.comeBack(w)
        await Moment.pass(600)
        check("안내 창이 비켰다가 돌아오기", gone && w.isVisible && w.alphaValue == 1 && w.frame == home, "\(w.alphaValue) \(w.frame)")
        w.close()
        // 끄다가 만 상태로 앱이 꺼졌으면 다음에 되돌린다.
        // GitHub의 Mac에서 한 번 실패한 적이 있어(2026-12-29) 여러 번 되풀이하고, 틀리면 무엇이 달랐는지 적는다.
        k.restore()
        var fixed = k, wrong: [String] = []
        for i in 0..<200 {
            on = [30, 184]; turned = []; d.set([28], forKey: "keySetup.turnedOff")
            let before = "적은 것 \(String(describing: d.object(forKey: "keySetup.turnedOff"))) 예전 \(String(describing: d.object(forKey: "keySetup.previous")))"
            fixed = setup(s)
            let left = d.object(forKey: "keySetup.turnedOff")
            if on != Set(ids) || fixed.state != .off || left != nil { wrong.append("\(i)번째: 켜진 것 \(on.sorted()) 상태 \(fixed.state) 한 일 \(turned) 남은 것 \(String(describing: left)) \(before)") }
        }
        check("끄다가 만 상태 복구", wrong.isEmpty, "\(wrong.count)번 \(wrong.prefix(3))")
        await stagger(fixed, d, dir)
        let real = KeySetup.targets.map { SystemKeys.live.uses($0.combo) }
        check("macOS 단축키 읽기", real.count == 3, "켜짐 \(real)")
    }
    /// 수락한 직후의 움직임을 몇 장면으로 남긴다.
    private static func stagger(_ k: KeySetup, _ d: UserDefaults, _ dir: URL) async {
        d.set(3, forKey: Pref.welcomeStep)
        let m = WelcomeModel(setup: k, defaults: d, permission: { true }, request: {}, capture: { true })
        let host = NSHostingView(rootView: WelcomeView(model: m, setup: k, close: {}))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: WelcomeView.size.width, height: WelcomeView.size.height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = host
        w.orderFrontRegardless()
        await Moment.pass(300)
        k.accept()
        for i in 0..<4 {
            await Moment.pass(150)
            EditorTest.snapshot(host, dir.appendingPathComponent("welcome-tick-\(i).png"))
        }
        w.close()
        d.removeObject(forKey: Pref.welcomeStep)
    }
    private static func shots(_ k: KeySetup, _ d: UserDefaults, step: Int, _ name: String, _ dir: URL) async {
        for dark in [false, true] {
            d.set(step, forKey: Pref.welcomeStep)
            let m = WelcomeModel(setup: k, defaults: d, permission: { step >= 2 && name != "done-locked" }, request: {}, capture: { true })
            if name == "keys" || name == "accepted" { d.set(2, forKey: Pref.welcomeStep); m.go(.shot); await m.take() }
            let host = NSHostingView(rootView: WelcomeView(model: m, setup: k, close: {}))
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: WelcomeView.size.width, height: WelcomeView.size.height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = host
            w.orderFrontRegardless()
            await Moment.pass(250)
            EditorTest.snapshot(host, dir.appendingPathComponent("welcome-\(name)-\(dark ? "dark" : "light").png"))
            w.close()
        }
        d.removeObject(forKey: Pref.welcomeStep)
    }
}
