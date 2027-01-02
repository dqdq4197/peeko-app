@testable import PeekoCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 권한 안내 카드. 이 Mac의 권한과 시스템 설정은 건드리지 않고, 가짜 설정 창과 가짜 권한으로 본다.
@MainActor
enum PermitTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-permit-\(getpid())", d = UserDefaults.box(suite), was = PermitCard.world
        defer { PermitCard.current?.close(); PermitCard.world = was; d.removePersistentDomain(forName: suite) }
        places(check); faces(dir, check)

        let area = CGRect(x: -22000, y: -22000, width: 1600, height: 1000), row = CGRect(x: -20900, y: -21500, width: 344, height: 64)
        var on = false, pane: CGRect?, front = false, asking = false, opened: [Permit] = [], asked: [Permit] = [], told = 0
        var half = false, reopened = 0, raised = 0, pointed = 0
        PermitCard.world = .init(allowed: { _ in on }, turned: { _ in half }, reopen: { reopened += 1 }, pane: { pane }, front: { front }, asking: { asking }, open: { opened.append($0) }, raise: { raised += 1 }, point: { pointed += 1 }, ask: { asked.append($0); return $0 == .keys }, defaults: d, level: .normal, area: { _ in area })
        func card() -> CGRect { PermitCard.current?.panel.frame ?? .null }
        func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1 }
        func seat(_ p: Permit = .screen) -> CGRect { PermitCard.seat(PermitCard.size(.guide, p), by: pane!, in: area) }

        // 설정이 앞에 나온 뒤에 떠나고, 그 창을 따라간다.
        PermitCard.lead(.screen, from: row, face: .row, home: { row }) { told += 1 }
        await Moment.pass(300)
        let stays = opened == [.screen] && PermitCard.current?.out == false && PermitCard.away.permit == nil && PermitCard.current?.panel.isVisible == false
        pane = CGRect(x: -21900, y: -21700, width: 700, height: 600); await Moment.pass(300)
        let behind = PermitCard.current?.out == false, hasty = raised
        await Moment.pass(1100); let nudged = raised; await Moment.pass(1500)
        check("설정이 뒤에 열리면 한 번만 앞으로 부름", hasty == 0 && nudged == 1 && raised == 1, "\(hasty) \(nudged) \(raised)")
        func win(_ n: String, _ r: CGRect, _ layer: Int = 0) -> [String: Any] { [kCGWindowOwnerName as String: n, kCGWindowLayer as String: layer, kCGWindowBounds as String: r.dictionaryRepresentation] }
        let q = win("UserNotificationCenter", CGRect(x: 300, y: 200, width: 260, height: 300)), big = win("Chrome", CGRect(x: 0, y: 0, width: 1200, height: 900))
        let hides = [SystemSettings.covered([big, q]), SystemSettings.covered([q, big]), SystemSettings.covered([win("Chrome", CGRect(x: 0, y: 0, width: 400, height: 900)), q]), SystemSettings.covered([win("WindowManager", CGRect(x: 0, y: 0, width: 1200, height: 900)), q]), SystemSettings.covered([big])]
        check("묻는 창이 가려졌을 때만 알림", hides == [true, false, false, false, false], "\(hides)")
        front = true; await SelfTest.until(2000) { PermitCard.current?.out == true }
        let left = PermitCard.away.permit == .screen
        await SelfTest.until(3000) { near(card(), seat()) }
        check("설정이 열리면 줄이 떨어져 나와 옆에 붙음", stays && behind && left && near(card(), seat()) && PermitCard.current?.look.face == .guide, "\(stays) \(behind) \(left) \(card())")
        pane = pane!.offsetBy(dx: 60, dy: -40); await SelfTest.until(1500) { near(card(), seat()) }
        let followed = near(card(), seat()), before = card()
        pane = pane!.offsetBy(dx: 640, dy: 0); await SelfTest.until(2000) { near(card(), seat()) }
        check("설정 창을 따라가고 자리가 없으면 반대쪽으로", followed && near(card(), seat()) && card().maxX < pane!.minX && before.minX > pane!.minX - 640, "\(before) \(card())")
        let there = pane; pane = nil; await SelfTest.until(1500) { PermitCard.current?.panel.isVisible == false }
        let hid = PermitCard.current?.panel.isVisible == false; pane = there; await SelfTest.until(1500) { PermitCard.current?.panel.isVisible == true }
        check("설정이 숨으면 함께 숨었다 돌아옴", hid && PermitCard.current?.panel.isVisible == true && near(card(), seat()), "\(hid)")
        let kept = d.dictionary(forKey: Pref.permitSeat)
        on = true; await SelfTest.until(2000) { PermitCard.current?.look.face == .done }
        let done = PermitCard.current?.look.face == .done && told == 0
        await SelfTest.until(4000) { PermitCard.current == nil }
        check("켜지면 제자리로 돌아가 알림", done && told == 1 && PermitCard.current == nil && PermitCard.away.permit == nil && d.object(forKey: Pref.permitSeat) == nil, "\(done) \(told)")

        // 켰지만 앱을 다시 열어야 할 때: 첫 줄에 체크하고, 설정을 닫아도 다시 여는 단추가 남는다.
        on = false; PermitCard.lead(.screen); await SelfTest.until(3000) { PermitCard.current?.out == true && near(card(), seat()) }
        let short = card().height; half = true; await SelfTest.until(2000) { PermitCard.current?.look.turned == true }; await Moment.pass(500)
        let taller = card().height == PermitCard.size(.guide, .screen, turned: true).height && card().height > short && PermitCard.current?.look.face == .guide
        if let v = PermitCard.current?.panel.contentView { EditorTest.snapshot(v, dir.appendingPathComponent("permit-turned.png")) }
        let held = pane; pane = nil; await Moment.pass(700); let remains = PermitCard.current?.panel.isVisible == true
        PermitCard.current?.press(.reopen); let seated = d.object(forKey: Pref.permitSeat) != nil
        pane = held; half = false; await SelfTest.until(2000) { PermitCard.current?.look.turned == false }; await Moment.pass(500)
        check("켠 것을 알아채고 다시 열기로 이어 감", taller && remains && seated && reopened == 1 && card().height == short, "\(taller) \(remains) \(seated) \(reopened) \(card())")
        PermitCard.current?.close()
        // 새로 켠 Peeko가 권한만 답하고 끝나는지. 창을 띄우거나 떠 있는 앱을 건드리지 않는다.
        func ask(_ p: String) async -> Int32 { await withCheckedContinuation { c in
            let t = Process(); t.executableURL = Bundle.main.executableURL; t.arguments = ["permit", p]; t.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try t.run() } catch { c.resume(returning: -1) }
        } }
        let real = [Permit.screen, .keys].map { $0.allowed ? Int32(0) : 1 }, heard = [await ask("screen"), await ask("keys")]
        check("새로 켠 Peeko에 권한을 물어봄", heard == real && PermitWatch.answer(["Peeko"]) == nil && PermitWatch.answer(["Peeko", "permit", "아무거나"]) == nil, "\(heard) \(real)")
        on = true

        // 이미 켜져 있으면 아무것도 띄우지 않는다.
        opened = []; PermitCard.lead(.control) { told += 1 }
        check("이미 켜져 있으면 바로 이어 감", told == 2 && opened.isEmpty && PermitCard.current == nil, "\(told) \(opened)")

        // macOS에 물어보라고 했는데 묻는 창이 뜨지 않으면 설정을 바로 연다.
        let shown = pane; on = false; front = false; pane = nil
        PermitCard.lead(.control, open: false); await Moment.pass(400); let patient = opened.isEmpty
        await SelfTest.until(3000) { !opened.isEmpty }; let direct = opened == [.control]; await Moment.pass(1000); let single = opened.count == 1
        opened = []; asking = true; PermitCard.lead(.control, open: false); await Moment.pass(1300); let left1 = opened.isEmpty
        asking = false; PermitCard.lead(.control, open: false); front = true; await Moment.pass(1300); let left2 = opened.isEmpty
        front = false; PermitCard.lead(.control, open: false); PermitCard.current?.close(); await Moment.pass(1300); let left3 = opened.isEmpty
        check("macOS가 묻지 않으면 설정을 바로 엶", patient && direct && single && left1 && left2 && left3, "\(patient) \(direct) \(single) \(left1) \(left2) \(left3)")
        on = true; pane = shown

        // 앱이 다시 열렸을 때
        d.set(kept, forKey: Pref.permitSeat); let old = NSRectFromString(kept?["frame"] as? String ?? "")
        let who = PermitCard.resume(home: { _ in row }), again = card(), face = PermitCard.current?.look.face
        await SelfTest.until(5000) { PermitCard.current == nil }
        let once = PermitCard.resume() == nil
        on = false; d.set(kept, forKey: Pref.permitSeat); let off = PermitCard.resume() == nil && d.object(forKey: Pref.permitSeat) == nil
        on = true; var stale = kept ?? [:]; stale["at"] = Date().timeIntervalSinceReferenceDate - 900; d.set(stale, forKey: Pref.permitSeat); let late = PermitCard.resume() == nil
        check("다시 열리면 있던 자리에서 이어 받음", who == .screen && face == .done && abs(again.minX - old.minX) < 1 && abs(again.maxY - old.maxY) < 1 && once && off && late, "\(old) \(again) \(once) \(off) \(late)")

        // 거절해 둔 권한은 먼저 권하고, 누르기 전에는 설정을 열지 않는다.
        on = false; opened = []; front = true
        PermitCard.offer(.mic); let one = PermitCard.current; PermitCard.offer(.mic); await Moment.pass(300)
        let quiet = opened.isEmpty && one === PermitCard.current && one?.out == false && one?.look.face == .offer
        one?.press(.open); await SelfTest.until(3000) { near(card(), seat(.mic)) }
        check("거절한 권한은 권하기만 하다 누르면 안내", quiet && opened == [.mic] && near(card(), seat(.mic)), "\(quiet) \(opened) \(card())")
        PermitCard.current?.press(.close); await SelfTest.until(2000) { PermitCard.current == nil }
        let shut = PermitCard.current == nil
        PermitCard.offer(.speech); await Moment.pass(100); Moment.stall(21); await SelfTest.until(1000) { PermitCard.current == nil }
        check("닫거나 그냥 두면 사라짐", shut && PermitCard.current == nil && told == 2, "\(shut) \(told)")

        // 녹화에 담지 못한 것은 끝난 뒤 하나씩, 한 번만 권한다.
        let kept0 = RecordLack.offered; RecordLack.offered = []; defer { RecordLack.offered = kept0 }
        on = false; front = false; pane = nil; opened = []; asked = []
        RecordLack.offer([]); let none = PermitCard.current == nil
        RecordLack.offer([.mic, .keys]); let c1 = PermitCard.current?.look
        let mic = c1?.permit == .mic && c1?.face == .offer && c1?.note == RecordLack.note && opened.isEmpty
        on = true; await SelfTest.until(3000) { PermitCard.current == nil }; let rest = RecordLack.offered == [.mic]
        on = false; RecordLack.offer([.mic, .keys]); let keys = PermitCard.current?.look.permit == .keys
        PermitCard.current?.press(.open); let first = asked == [.keys] && opened.isEmpty
        await SelfTest.until(3000) { !opened.isEmpty }; let opens = opened == [.keys]
        PermitCard.current?.close(); RecordLack.offer([.mic, .keys]); let again2 = PermitCard.current == nil
        check("담지 못한 것은 녹화 뒤에 한 번만 권함", none && mic && rest && keys && first && opens && again2, "\(none) \(mic) \(rest) \(keys) \(first) \(opens) \(again2)")
        RecordLack.offered = []; RecordLack.offer([.mic, .camera]); on = false
        await Moment.pass(100); PermitCard.current?.press(.close); await SelfTest.until(2000) { PermitCard.current == nil }
        await Moment.pass(300); check("닫으면 다음 것을 권하지 않음", PermitCard.current == nil && RecordLack.offered == [.mic], "\(RecordLack.offered)")
        // 다음 녹화가 시작되면 권하지 않고, 떠 있던 것도 거둔다. 그 녹화가 끝나면 다시 권한다.
        let free = RecordLack.busy; defer { RecordLack.busy = free }
        RecordLack.offered = []; RecordLack.busy = { true }; RecordLack.offer([.keys]); let hush = PermitCard.current == nil && RecordLack.offered.isEmpty
        RecordLack.busy = { false }; RecordLack.offer([.keys]); let up = PermitCard.current != nil
        RecordLack.withdraw(); let gone = PermitCard.current == nil; RecordLack.offer([.keys]); let back = PermitCard.current?.look.permit == .keys
        check("녹화하는 중에는 권하지 않음", hush && up && gone && back, "\(hush) \(up) \(gone) \(back)")
        // 설정의 다른 화면이 이미 앞에 있어도 제 화면을 연 뒤에 따라간다.
        opened = []; front = true; pane = CGRect(x: -21500, y: -21700, width: 700, height: 600)
        PermitCard.current?.press(.open); await Moment.pass(400); let waits = PermitCard.current?.look.face == .offer && opened.isEmpty
        await SelfTest.until(3000) { !opened.isEmpty }; let right = opened == [.keys]
        await SelfTest.until(3000) { PermitCard.current?.look.face == .guide }; let goes = PermitCard.current?.look.face == .guide
        // macOS가 묻는 창이 함께 떠 있으면 답한 뒤에 연다.
        opened = []; asking = true; PermitCard.lead(.keys, open: false); await Moment.pass(1500); let polite = opened.isEmpty && PermitCard.current?.out == false
        asking = false; await SelfTest.until(3000) { !opened.isEmpty }; let then = opened == [.keys]
        PermitCard.current?.close(); front = false; pane = nil
        check("묻는 창에 답할 때까지 기다림", polite && then, "\(polite) \(then)")
        check("설정이 이미 떠 있어도 제 화면을 엶", waits && right && goes, "\(waits) \(right) \(goes)")
        check("담지 못하는 것을 한 번에 알림", RecordLack.told([]) == nil && RecordLack.told([.mic]) == "마이크 권한이 없어 목소리 없이 녹화합니다" && RecordLack.told([.mic, .camera, .keys]) == "마이크, 카메라, 입력 모니터링 권한이 없어 목소리, 내 모습, 누른 키 없이 녹화합니다", "")
        await line(dir, check)
    }

    private static func places(_ check: (String, Bool, String) -> Void) {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 860), size = CGSize(width: 268, height: 160)
        let r = PermitCard.seat(size, by: CGRect(x: 100, y: 200, width: 700, height: 600), in: area), l = PermitCard.seat(size, by: CGRect(x: 700, y: 200, width: 700, height: 600), in: area)
        let i = PermitCard.seat(size, by: CGRect(x: 100, y: 40, width: 1240, height: 780), in: area), low = PermitCard.seat(size, by: CGRect(x: 100, y: -400, width: 700, height: 600), in: area)
        check("안내가 앉는 자리", r.minX == 814 && r.maxY == 650 && l.maxX == 686 && i.maxX == 1324 && i.minY == 56 && low.minY == 10 && [r, l, i, low].allSatisfy(area.contains), "\(r) \(l) \(i) \(low)")
        func w(_ pid: Int, _ layer: Int, _ r: CGRect) -> [String: Any] { [kCGWindowOwnerPID as String: pid_t(pid), kCGWindowLayer as String: layer, kCGWindowBounds as String: r.dictionaryRepresentation] }
        let all = [w(7, 0, CGRect(x: 300, y: 200, width: 420, height: 300)), w(9, 0, CGRect(x: 0, y: 0, width: 1400, height: 800)), w(7, 0, CGRect(x: 100, y: 50, width: 720, height: 600)), w(7, 25, CGRect(x: 0, y: 0, width: 1440, height: 900))]
        let got = SystemSettings.pick(all, pid: 7, top: 900), none = SystemSettings.pick(all, pid: 8, top: 900)
        check("시스템 설정 창 고르기", got == CGRect(x: 100, y: 250, width: 720, height: 600) && none == nil, "\(String(describing: got))")
        let a = CGRect(x: 0, y: 0, width: 344, height: 64), b = CGRect(x: 600, y: 300, width: 268, height: 160), path = (0...20).map { PermitCard.along(a, b, Double($0) / 20) }
        check("날아가는 길", path.first == a && path.last.map { abs($0.minX - 600) < 0.01 && abs($0.minY - 300) < 0.01 && abs($0.width - 268) < 0.01 } == true && zip(path, path.dropFirst()).allSatisfy { $0.minX <= $1.minX + 0.01 } && path[4].minX > 200, "\(path[4])")
        check("권한마다 설정의 제 목록을 엶", Set(Permit.allCases.map(\.settings)).count == 6 && Permit.allCases.allSatisfy { $0.settings.absoluteString.contains("Privacy_") } && Permit.screen.steps.count == 2 && Permit.keys.steps.count == 2, "")
        func v(_ a: Int, _ b: Int) -> Era { Era.of(OperatingSystemVersion(majorVersion: a, minorVersion: b, patchVersion: 0)) }
        let eras = [v(14, 0), v(26, 4), v(27, 0), v(27, 2), v(27, 3), v(28, 0)] == [.classic, .classic, .renamed, .renamed, .split, .split]
        let seen = Era.allCases.map { e -> (String, Int, Bool, Bool) in Era.forced = e; defer { Era.forced = nil }; return (Permit.control.name, Permit.control.steps.count, Permit.control.addable, Permit.control.silent) }
        check("macOS마다 맞는 이름과 차례로 안내", eras && Set(seen.map(\.0)).count == 3 && seen.map(\.1) == [1, 1, 3] && seen.map(\.2) == [true, true, false] && seen.map(\.3) == [false, false, true], "\(eras) \(seen)")
        let hot = KeyCombo(kVK_F19, [.control, .option, .shift, .command]), plain = KeyCombo(0, .command), me = getpid()
        let before = KeyEar.outside(hot, to: 1), held = HotKeys.shared.register(hot) {}, kept = KeyEar.outside(hot, to: 1), others = KeyEar.outside(plain, to: 1), mine = KeyEar.outside(plain, to: me)
        HotKeys.shared.removeAll(); let after = KeyEar.outside(hot, to: 1)
        check("Peeko에 누른 키와 Peeko의 단축키는 보여 주지 않음", before && held && !kept && others && !mine && after, "\(before) \(held) \(kept) \(others) \(mine) \(after)")
    }

    /// 카드의 모든 모습. 글이 카드 밖으로 넘치지 않는지도 본다.
    private static func faces(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        var over: [String] = []
        let all: [(Permit, PermitCard.Face, Bool)] = Permit.allCases.flatMap { [($0, .offer, false), ($0, .guide, false), ($0, .row, false)] } + [(.screen, .guide, true), (.control, .guide, true), (.screen, .done, false)]
        for e in Era.allCases { Era.forced = e; defer { Era.forced = nil }; for (p, f, adding) in all where e == .classic || p == .control && !(adding && !p.addable) {
            let look = PermitCard.Look(p, f), size = PermitCard.size(f, p, adding: adding); look.adding = adding
            let need = NSHostingView(rootView: PermitCardView(look: look, act: { _ in }, plain: true).content(f).frame(width: size.width).fixedSize()).fittingSize
            if need.width > size.width + 0.5 || need.height > size.height + 0.5 || need.height < size.height - 10 { over.append("\(p) \(f) \(adding) \(need) \(size)") }
            for dark in [false, true] where f != .row {
                let v = NSHostingView(rootView: PermitCardView(look: look, act: { _ in }, plain: true)); v.sizingOptions = []; v.frame = CGRect(origin: .zero, size: size); v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                EditorTest.snapshot(v, dir.appendingPathComponent("permit-\(p)-\(f)\(adding ? "-add" : "")\(e == .classic ? "" : "-\(e)")-\(dark ? "dark" : "light").png"))
            }
        } }
        // 녹화 뒤에 권하는 카드. 이름과 까닭이 잘리지 않아야 한다.
        let missed = PermitCard.Look(.keys, .offer), room = PermitCard.size(.offer, .keys); missed.note = RecordLack.note
        for dark in [false, true] {
            let v = NSHostingView(rootView: PermitCardView(look: missed, act: { _ in }, plain: true)); v.sizingOptions = []; v.frame = CGRect(origin: .zero, size: room); v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            EditorTest.snapshot(v, dir.appendingPathComponent("permit-missed-\(dark ? "dark" : "light").png"))
        }
        // 날아가는 도중의 모습
        for (i, mix) in [0.2, 0.5, 0.8].enumerated() {
            let look = PermitCard.Look(.screen, .guide), r = PermitCard.along(CGRect(x: 0, y: 0, width: 344, height: 64), CGRect(origin: CGPoint(x: 600, y: 200), size: PermitCard.size(.guide, .screen)), mix * 0.42)
            look.last = .row; look.mix = mix
            let v = NSHostingView(rootView: PermitCardView(look: look, act: { _ in }, plain: true)); v.sizingOptions = []; v.frame = CGRect(origin: .zero, size: r.size); v.appearance = NSAppearance(named: .aqua)
            EditorTest.snapshot(v, dir.appendingPathComponent("permit-fly-\(i).png"))
            // 내용이 카드보다 커도 카드를 밀어내지 않아야 위가 잘리지 않는다.
            let fits = NSHostingController(rootView: PermitCardView(look: look, act: { _ in }, plain: true)).sizeThatFits(in: r.size)
            if abs(fits.width - r.width) > 0.5 || abs(fits.height - r.height) > 0.5 { over.append("날아가는 중 \(mix) \(fits) \(r.size)") }
        }
        check("안내의 글이 카드에 들어맞음", over.isEmpty, over.joined(separator: " / "))
    }

    /// 창 안의 줄: 있을 때, 떠났을 때, 켜졌을 때.
    private static func line(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let spot = PermitSpot(), v = NSHostingView(rootView: PermitRow(.screen, spot, action: ("허용…", {})).frame(width: 368).padding(16))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 400, height: 96), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = v; let none = spot.rect == nil
        w.orderFrontRegardless(); await Moment.pass(100)
        let r = spot.rect
        for dark in [false, true] {
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.backgroundColor = .windowBackgroundColor
            let f = NSHostingView(rootView: PermitRow(.screen, PermitSpot(), action: ("허용…", {})).frame(width: 368).padding(16).background(Color(nsColor: .windowBackgroundColor)))
            f.frame = CGRect(x: 0, y: 0, width: 400, height: 96); f.appearance = w.appearance
            EditorTest.snapshot(f, dir.appendingPathComponent("permit-row-\(dark ? "dark" : "light").png"))
        }
        w.close()
        check("카드가 돌아올 자리", none && r == CGRect(x: -19984, y: -19984, width: 368, height: 64) && spot.rect == nil, "\(String(describing: r))")
    }
}
