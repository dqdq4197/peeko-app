@testable import PeekoCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 이 Mac의 macOS 단축키와 권한은 건드리지 않고, 가짜 설정으로 첫 실행 안내를 확인한다.
@MainActor
enum WelcomeTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-welcome-\(getpid())", d = UserDefaults.box(suite)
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
        await shots(k, d, step: 2, "manual", dir)
        on = []
        k.check()
        check("못 끄면 안내하고 직접 끄면 이어 가기", waits && still && k.state == .on && KeySetup.targets.allSatisfy(k.assigned), "")
        stuck = false
        k.restore()

        // 권한 때문에 다시 열려도 이어서 한다.
        var ok = false, asked = 0, took = false, tries = 0
        let picture = dir.appendingPathComponent("first.png")
        if let i = ImageRenderer(content: WelcomeScene()).cgImage { try? Library.writePNG(i, to: picture, scale: 1) }
        let m = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: { asked += 1 }, capture: { tries += 1; return took ? .file(picture) : .cancelled })
        let first = m.step == .hello
        m.go(.permission); m.away(); m.back(); m.ask(); m.back()
        let early = m.returned
        m.away(); m.back()
        check("다시 열기는 권한을 켜러 다녀온 뒤에만", !early && m.returned, "")
        let again = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: {}, capture: { .none })
        let resumed = again.step == .permission && again.asked && !again.allowed
        ok = true
        let back = WelcomeModel(setup: k, defaults: d, permission: { ok }, request: {}, capture: { .none })
        m.tick()
        check("권한을 켜고 다시 열면 이어 가기", first && asked == 1 && resumed && back.step == .permission && back.allowed && m.allowed && m.step == .permission, "")
        m.go(.permission); let skipped = m.step == .keys
        m.back(.permission); let looked = m.step == .permission
        m.back(.keys); let held = m.step == .permission
        m.go(.permission)
        check("켜져 있으면 권한은 건너뛰고, 지나온 단계만 다시 보기", skipped && looked && held && m.step == .keys && m.keys == .offer, "\(m.step)")
        // 단축키를 넘겨받지 않아도 지금 단축키로 첫 장은 찍어 본다.
        m.skipKeys()
        let pressing = m.keys == .press && k.state == .off
        async let one: Void = m.take(), two: Void = m.take()
        _ = await (one, two)
        let returned = m.step == .keys && m.canceled && !m.shot && tries == 1
        took = true
        await m.take()
        check("첫 장: 두 번 불러도 한 번만, 취소하면 머물고, 찍으면 다음으로", pressing && returned && m.keys == .took && m.photo?.url == picture && !m.canceled && !m.taking, "\(tries)")
        let locked = WelcomeModel(setup: k, defaults: d, permission: { false }, request: {}, capture: { .none })
        locked.go(.keys); k.accept(); let set = locked.keys == .set
        k.restore(); locked.skipKeys()
        check("권한이 없으면 찍어 보라고 하지 않음", set && locked.step == .done, "\(locked.step)")
        locked.back(.keys)
        check("거절한 뒤 돌아오면 다시 묻고, 거절한 동안에는 지정되지 않은 키를 보이지 않음", locked.keys == .offer && locked.listsKeys && m.keys == .took && !m.listsKeys, "\(locked.keys) \(m.listsKeys)")
        // 직접 끄기를 기다리다가 권한 단계로 돌아가 닫아도 macOS 단축키를 돌려준다.
        let was = (on, stuck, d.bool(forKey: Pref.welcomed)); stuck = true; on = Set(ids); turned = []
        d.removeObject(forKey: Pref.welcomed); k.accept(); let hung = k.state == .manual
        locked.back(.permission); locked.closed()
        check("도중에 닫아도 끈 macOS 단축키를 돌려줌", hung && k.state == .off && ids.allSatisfy { turned.contains("\($0)+") } && !d.bool(forKey: Pref.welcomed), "\(k.state) \(turned)")
        (on, stuck) = (was.0, was.1); d.set(was.2, forKey: Pref.welcomed); turned = []
        // 켰지만 다시 열어야 하는 것을 알아채고, 권한을 켜기 전에 닫으면 다음에 하던 곳부터 나온다.
        var half = false
        d.set(1, forKey: Pref.welcomeStep)
        let w0 = WelcomeModel(setup: k, defaults: d, permission: { false }, fresh: { half }, request: {}, capture: { .none })
        w0.tick(); let notYet = !w0.turned; half = true; w0.tick(); let knows = w0.turned
        w0.closed(); let kept0 = !d.bool(forKey: Pref.welcomed) && d.integer(forKey: Pref.welcomeStep) == 1
        d.set(true, forKey: Pref.welcomed); w0.closed(); let review = d.object(forKey: Pref.welcomeStep) == nil
        d.removeObject(forKey: Pref.welcomed); w0.go(.keys); w0.closed(); let chose = d.bool(forKey: Pref.welcomed); d.removeObject(forKey: Pref.welcomed)
        check("켠 것을 바로 알아챔", notYet && knows, "\(notYet) \(knows)")
        check("권한을 켜기 전에 닫으면 다음에 이어서 나옴", kept0 && review && chose, "\(kept0) \(review) \(chose)")
        m.finished()
        check("끝나면 다시 나오지 않음", d.bool(forKey: Pref.welcomed) && d.object(forKey: Pref.welcomeStep) == nil, "")
        await opens(k, d, dir, check)
        // 창을 그대로 떠낸 그림에는 흐림이 빠진다. 글이 흐린 화면 위에서 읽히는지는 이 그림으로 본다.
        d.set(1, forKey: Pref.welcomeStep)
        for dark in [false, true] {
            let r = ImageRenderer(content: WelcomeView(model: WelcomeModel(setup: k, defaults: d, permission: { false }, request: {}, capture: { .none }), setup: k, close: {}).environment(\.colorScheme, dark ? .dark : .light))
            r.scale = 1
            if let i = r.cgImage { try? Library.writePNG(i, to: dir.appendingPathComponent("welcome-blur-\(dark ? "dark" : "light").png"), scale: 1) }
        }
        d.removeObject(forKey: Pref.welcomeStep)

        await shots(k, d, step: 1, "turned", dir)
        on = []; await shots(k, d, step: 2, "empty", dir); on = Set(ids)
        for (i, name) in [(0, "hello"), (1, "permission"), (2, "keys")] { await shots(k, d, step: i, name, dir) }
        k.accept()
        for (i, name) in [(1, "seen"), (2, "press"), (2, "took"), (3, "done")] { await shots(k, d, step: i, name, dir) }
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
        k.restore(); on = [30, 184]; turned = []; d.set([28], forKey: "keySetup.turnedOff")
        let fixed = setup(s), left = d.object(forKey: "keySetup.turnedOff")
        check("끄다가 만 상태 복구", on == Set(ids) && fixed.state == .off && left == nil, "켜진 것 \(on.sorted()) 상태 \(fixed.state) 한 일 \(turned) 남은 것 \(String(describing: left))")
        await stagger(fixed, d, dir)
        let real = KeySetup.targets.map { SystemKeys.live.uses($0.combo) }
        check("macOS 단축키 읽기", real.count == 3, "켜짐 \(real)")
    }
    /// 수락한 직후의 움직임을 몇 장면으로 남긴다.
    private static func stagger(_ k: KeySetup, _ d: UserDefaults, _ dir: URL) async {
        d.set(2, forKey: Pref.welcomeStep)
        let m = WelcomeModel(setup: k, defaults: d, permission: { true }, request: {}, capture: { .none })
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
    /// 영역을 고르듯 열리고, 메뉴 막대로 들어간다.
    private static func opens(_ k: KeySetup, _ d: UserDefaults, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        d.removeObject(forKey: Pref.welcomeStep)
        func window() async -> (NSWindow, WelcomeModel) {
            let m = WelcomeModel(setup: k, defaults: d, permission: { false }, request: {}, capture: { .none })
            m.opening = true
            let w = WelcomeWindow.make(m) { _ in }
            w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua); w.setFrameOrigin(CGPoint(x: -20000, y: -20000))
            w.orderFrontRegardless(); await Moment.pass(60)
            return (w, m)
        }
        let (w, m) = await window()
        var times = 0
        WelcomeOpening.run(w, landing: WelcomeView.landing, level: .normal) { times += 1; m.opening = false }
        if Motion.still {
            check("동작 줄이기: 여는 모션 없이 바로 보임", times == 1 && w.alphaValue == 1 && WelcomeOpening.current == nil, "")
            check("동작 줄이기: 닫을 때도 그냥 닫힘", !WelcomeLeaving.run(w, to: CGRect(x: -19000, y: -19000, width: 20, height: 20), level: .normal) {}, "")
            w.close(); return
        }
        // 창이 저절로 커지면 모서리가 모일 자리도 어긋난다.
        check("안내 창은 정한 크기 그대로", w.frame.size == WelcomeView.size, "\(w.frame.size)")
        check("점검하는 창은 화면 밖에 머묾", w.screen == nil && w.isVisible, "\(w.frame)")
        let hidden = w.alphaValue == 0 && times == 0
        if let o = WelcomeOpening.current {
            for (i, t) in [0.2, 0.7, 1.0, 1.3, 1.6].enumerated() { if let v = o.stage { o.draw(t); picture(v, dir.appendingPathComponent("welcome-open-\(i).png")) } }
            w.alphaValue = 0
        }
        await Moment.pass(2600)
        check("영역을 고르듯 열리고 눈을 뜸", hidden && times == 1 && w.alphaValue == 1 && !m.opening && WelcomeOpening.current == nil, "\(times) \(w.alphaValue)")
        let (w2, m2) = await window()
        var early = 0
        WelcomeOpening.run(w2, landing: WelcomeView.landing, level: .normal) { early += 1; m2.opening = false }
        await Moment.pass(300); WelcomeOpening.current?.finish()
        let cut = w2.alphaValue == 1 && early == 1 && !m2.opening
        await Moment.pass(3000)
        check("여는 모션을 건너뛰면 바로 보이고 한 번만 끝남", cut && early == 1, "\(early)")
        // 모서리가 모인 자리는 아이콘의 모서리와 같아야 한다.
        let r = WelcomeView.landing, b = WelcomeView.big
        check("모서리가 아이콘 한가운데로 모임", abs(r.midX - b.midX) < 0.01 && abs(r.midY - b.midY) < 0.01 && b.contains(r), "\(r)")
        var arrived = 0
        let went = WelcomeLeaving.run(w2, to: CGRect(x: -19000, y: -19000, width: 20, height: 20), level: .normal) { arrived += 1 }
        w2.close()
        await Moment.pass(3400)
        check("마치면 메뉴 막대 아이콘으로 들어감", went && arrived == 1, "\(arrived)")
        check("갈 곳이 없으면 그냥 닫힘", !WelcomeLeaving.run(w, to: nil, level: .normal) {}, "")
        w.close()
    }
    private static func picture(_ v: NSView, _ url: URL) {
        guard let l = v.layer, let c = CGContext(data: nil, width: Int(v.bounds.width), height: Int(v.bounds.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor.rgb(0xB9C4F4).cgColor); c.fill(v.bounds); l.render(in: c)
        if let i = c.makeImage() { try? Library.writePNG(i, to: url, scale: 1) }
    }
    private static func shots(_ k: KeySetup, _ d: UserDefaults, step: Int, _ name: String, _ dir: URL) async {
        for dark in [false, true] {
            d.set(step, forKey: Pref.welcomeStep)
            let m = WelcomeModel(setup: k, defaults: d, permission: { step >= 1 && name != "permission" && name != "turned" }, fresh: { name == "turned" }, request: {}, capture: { .file(dir.appendingPathComponent("first.png")) })
            if name == "took" { await m.take() }
            let w = WelcomeWindow.make(m) { _ in }, host = w.contentView!
            w.isReleasedWhenClosed = false; w.setFrameOrigin(CGPoint(x: -20000, y: -20000))
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.orderFrontRegardless()
            if name == "turned" { m.tick() }
            await Moment.pass(name == "seen" ? 1700 : 700)
            EditorTest.snapshot(host, dir.appendingPathComponent("welcome-\(name)-\(dark ? "dark" : "light").png"))
            w.close()
        }
        d.removeObject(forKey: Pref.welcomeStep)
    }
}
