@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 시간 줄 늘려 보기: 자리 셈, 벌리기와 밀기, 재생 따라가기, 끝에서 흐르기, 촘촘한 썸네일.
@MainActor
enum StretchTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 사용자의 음악 폴더에 쓰지 않게 따로 둔다.
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("stretch-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false }
        do { try await window(dir, check) } catch { check("시간 줄 늘려 보기", false, "\(error)") }
        do { try await long(dir, check) } catch { check("긴 영상 늘려 보기", false, "\(error)") }
    }
    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "stretch.mov"); MovieNote.setClicks([ClickSpot(t: 2.5, x: 0.3, y: 0.4), ClickSpot(t: 7, x: 0.7, y: 0.6)], url)
        guard let m = await MovieModel.load(url) else { check("늘려 보기 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("stretch-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let pad = find(host, StripGestures.Pad.self) else { check("손가락 받는 자리", false, ""); return }
        let all = m.stripWidth, base = m.ruler(all)
        check("처음에는 전체가 보임", !m.reach.stretched && base.lead == 0 && abs(base.x(0) - 12) < 0.01 && abs(base.x(10) - (all - 12)) < 0.01 && pad.bounds.width == all && pad.hitTest(.zero) == nil, "\(all) \(pad.bounds)")

        // 벌리기: 가리킨 때는 제자리, 한계, 다시 전체로
        let p = base.x(6); m.stretch(to: 5, at: p, all); let r = m.ruler(all)
        check("가리킨 때가 제자리에 있음", abs(r.x(6) - p) < 0.01 && abs(r.per * 5 - base.per) < 1e-9, "\(r.x(6)) \(p)")
        m.stretch(to: 1e6, at: p, all); let top = m.reach.scale; m.stretch(to: 0.1, at: p, all)
        check("너무 늘거나 줄지 않음", top == m.furthest(all) && m.reach == Reach(), "\(top)")
        m.stretch(to: 5, at: base.x(10), all); check("끝을 벌리면 끝에 머묾", abs(m.ruler(all).x(10) - (all - 12)) < 0.01, "")
        check("밀면 끝에서 멈춤", m.slide(500, all) == 0 && m.slide(-1e5, all) < -1000 && m.reach.lead == 0, "")
        pad.scroll(-30, 2, fine: true, zooms: false, at: 100); let one = m.ruler(all); check("두 손가락으로 왼쪽으로 밀면 뒤가 보임", abs(one.x(0) - (12 - 30)) < 0.01, "\(one.x(0))")
        pad.scroll(0, -1, fine: false, zooms: false, at: 100); check("마우스 휠로도 밀림", m.ruler(all).lead > one.lead, "")
        pad.scroll(0, 40, fine: true, zooms: true, at: 200); check("⌘를 누르고 굴리면 늘어남", abs(m.reach.scale - 5 * exp(0.4)) < 0.01, "\(m.reach.scale)")
        m.stretch(to: 1, at: 0, all); check("줄이지 않았으면 휠은 그냥 지나감", !pad.scroll(0, 5, fine: true, zooms: false, at: 0), "")

        // 진짜 스크롤 이벤트. 시간 줄 위의 것만 받고, 관성은 이어받는다.
        func wheel(_ dx: Int32, _ at: CGPoint, momentum: Int64 = 0) -> Bool? {
            guard let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return nil }
            c.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            c.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(w.windowNumber)) // 창 번호
            guard let e = NSEvent(cgEvent: c), e.window === w else { return nil }
            return pad.take(e, at: at)
        }
        m.stretch(to: 4, at: 0, all)
        if wheel(-40, CGPoint(x: 300, y: 40)) != nil {
            let a = m.ruler(all).lead, up = wheel(-40, CGPoint(x: 300, y: 500)), b = m.ruler(all).lead, glide0 = wheel(-40, CGPoint(x: 300, y: 500), momentum: 2)
            let on = wheel(-40, CGPoint(x: 300, y: 40)), glide = wheel(-40, CGPoint(x: 300, y: 500), momentum: 2)
            check("시간 줄 위의 스크롤만 받음", a > 0 && up == false && a == b && glide0 == false && on == true && glide == true, "\(a) \(b)")
        } else { check("시간 줄 위의 스크롤만 받음", false, "이벤트에 창이 없음") }
        m.stretch(to: 1, at: 0, all)

        // 줄마다 넣고 늘려 본다
        m.roomy = true
        m.setZoom(true); m.addEffect(.whoosh, at: 5.2); m.addEffect(.ding, at: 8)
        let song = dir.appendingPathComponent("stretch-song.wav"); try MusicTest.tone(song, 500, 12) { 0.2 + 0.6 * abs(sin($0 * 3)) }; m.addSound(song, at: nil)
        let asked = Date()
        for _ in 0..<SelfTest.patient(150) where m.tune == nil || m.effects.count < 2 { await nap(20) }
        // GitHub의 Mac에서 효과음이 들어가지 않는 까닭을 남긴다. 기준은 바꾸지 않는다.
        func note(_ n: String) { print("INFO  늘려 보기 \(n): 효과음 \(m.effects.map { "\($0.name)@\($0.at)" }), 음악 \(m.tune?.name ?? "없음"), 넣는 중 \(m.incoming ?? "없음"), 저장 중 \(m.progress != nil), 닫힘 \(m.closed), \(String(format: "%.1f초", Date().timeIntervalSince(asked)))") }
        note("소리 넣은 뒤")
        if m.tune == nil || m.effects.count < 2 {
            for c in [Chime.whoosh, .ding] {
                let t = Date()
                do { let u = try c.url(), made = Date().timeIntervalSince(t); let s = try await Song.load(u); print("INFO  \(c.name) 직접 읽기: 됨 \(s.seconds)초, 만들기 \(made), 모두 \(Date().timeIntervalSince(t))") }
                catch { print("INFO  \(c.name) 직접 읽기: 안 됨 \(error), \(Date().timeIntervalSince(t))초, 파일 \((try? FileManager.default.contentsOfDirectory(atPath: Chime.folder.path)) ?? [])") }
            }
            note("직접 읽은 뒤")
        }
        await nap(500); m.open(nil); m.dropPick(); await nap(400); m.seek(5); await nap(300); snap("whole")
        let before = m.reel, zooms = m.zooms, steps = m.done.count
        m.stretchMore(); await nap(350); m.stretchMore(); await nap(700); for _ in 0..<SelfTest.patient(30) where (m.closeups[48]?.count ?? 0) < 12 || [20, 25, 30].contains(where: { m.closeups[48]?[$0] == nil }) { await nap(50) }; let mid = m.ruler(m.stripWidth)
        check("＋ 두 번이면 네 배, 재생선은 제자리", abs(m.reach.scale - 4) < 0.01 && abs(mid.x(5) - base.x(5)) < 1, "\(m.reach) \(mid.x(5))"); snap("near")
        check("그림이 촘촘해짐", m.cells == 48 && (m.closeups[48]?.count ?? 0) >= 12, "\(m.closeups[48]?.count ?? 0)")
        let g = [20, 25, 30].map { i in m.closeups[48]?[i].map { Int(EditorTest.pixel($0, $0.width / 2, $0.height * 3 / 4)[0]) } ?? -1 }
        check("촘촘한 그림도 그때의 장면", g[0] >= 0 && g[0] < g[1] && g[1] < g[2], "\(g)")
        check("보는 것만 바뀌고 영상은 그대로", m.reel == before && m.zooms == zooms && m.done.count == steps && !m.reel.isCut(5), "")

        // 마우스: 누른 자리가 그때, 끝에서 흐르기
        let left: CGFloat = 14 + PlayButton.width + 10, film = StripFoot.height + EffectLane.height + MusicLane.height + ZoomLane.height + 24 + 24 + TimeRule.room
        func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: left + x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        mouse(.leftMouseDown, mid.x(5.4), film); await nap(20); mouse(.leftMouseUp, mid.x(5.4), film); await nap(200)
        check("늘린 필름을 누르면 바로 그때", abs(m.time - 5.4) < 0.01, "\(m.time)")
        if abs(m.time - 5.4) >= 0.01 { note("누른 뒤"); print("INFO  누른 자리 \(left + mid.x(5.4)),\(film) 창 \(host.bounds.size) 줄 너비 \(all)/\(m.stripWidth) 받은 것 \(host.hitTest(CGPoint(x: left + mid.x(5.4), y: film)).map { "\(type(of: $0)) \($0.convert($0.bounds, to: nil))" } ?? "없음")"); snap("missed") }
        let lead = m.ruler(all).lead
        mouse(.leftMouseDown, 300, film); await nap(20); for i in 1...6 { mouse(.leftMouseDragged, 300 + (all - 310) * CGFloat(i) / 6, film); await nap(16) }
        await nap(500); let ran = m.ruler(all), at = m.reel.joined(m.time); mouse(.leftMouseUp, all - 10, film); await nap(150)
        check("끝까지 끌면 줄이 흐르고 재생선이 따라감", ran.lead > lead + 0.3 && abs(ran.x(at) - min(all - 10, ran.x(10))) < 8, String(format: "%.2f → %.2f", lead, ran.lead))
        let runs = [60, 30, 12].map { n in (0..<n).reduce(CGFloat(0)) { d, _ in d + Tow.shift(1, 1 / Double(n)) } }
        check("바쁜 Mac에서도 같은 빠르기로 흐름", runs.allSatisfy { abs($0 - 540) < 0.5 } && Tow.shift(1, 3) == 135 && Tow.shift(-0.5, 0.05) == -13.5, "\(runs)")
        let rest = m.ruler(all).lead; await nap(200); check("놓으면 멈춤", m.ruler(all).lead == rest && !m.tow.held && m.tow.slid == 0, "")
        // 효과음을 끝까지 끌어도 포인터에 붙어 있다
        m.seek(5); await nap(500); m.reach.lead = 4.4; await nap(100)
        guard let e = m.effects.first(where: { $0.at == 5.2 }) else { note("효과음 없음"); check("끌 효과음이 있음", false, ""); return }
        let r2 = m.ruler(all), y = StripFoot.height + 13, grab = r2.x(5.2) + 6
        mouse(.leftMouseDown, grab, y); await nap(20); for i in 1...6 { mouse(.leftMouseDragged, grab + (all - 8 - grab) * CGFloat(i) / 6, y); await nap(16) }
        await nap(300); let r3 = m.ruler(all), now = m.effects.first { $0.id == e.id }.flatMap { m.place($0)?.at } ?? -1
        check("효과음도 흐르는 줄을 따라감", r3.lead > r2.lead + 0.2 && abs(r3.x(now) - (all - 14)) < 10, String(format: "%.2f초 %.1f/%.1f", now, r3.x(now), all - 14)); snap("tow")
        mouse(.leftMouseUp, all - 8, y); await nap(200); m.undo(); check("한 번에 되돌림", m.effects.first { $0.id == e.id }?.at == e.at, "")
        m.open(nil); m.dropPick(); await nap(500)

        // 재생선이 밖에 있을 때
        m.seek(1); await nap(500); check("다른 때로 옮기면 그리로 데려옴", m.ruler(all).shows(1), ""); m.slide(1500, all); await nap(300); snap("away")
        check("밀어 두면 재생선은 밖에", !m.ruler(all).shows(1), ""); let high = film + 24 + Perch.room - HeadTime.height / 2
        mouse(.leftMouseDown, 40, high); await nap(30); mouse(.leftMouseUp, 40, high); await nap(500); check("끝에 붙은 때를 누르면 돌아감", m.ruler(all).shows(1) && m.time == 1, "\(m.ruler(all).lead)")
        // 재생하며 따라가기. 재생기 대신 때만 흘려 본다.
        m.reach.lead = 0; m.tow.held = false
        m.seek(0); await nap(300); m.togglePlay(); await SelfTest.play(m, to: 2.5); let run = m.ruler(all), here = m.reel.joined(m.time), spot = run.x(here); m.togglePlay()
        check("재생하면 줄이 흐름", here > 1.9 && here < 5 && run.lead > 0.1 && spot < all * 0.79 && spot > all * 0.6, String(format: "%.2f초 %.0f/%.0f", here, spot, all))

        // 보는 구간 막대
        let own = all - 24, foot = StripFoot.height / 2, t = m.rail(own), far = RailSpan(width: 776, total: 600, least: 3, lead: 597, seen: 3)
        check("막대가 보이는 곳과 맞음", abs(t.own - own / 4) < 1 && far.own == 34 && abs(far.x + 34 - 776) < 0.01 && abs(far.seen(far.own(40)) - 40) < 1e-9, "\(t) \(far.x)")
        func holds(_ r: RailSpan) -> Bool {
            for k in [0, 0.5, 1] { let p = r.place(r.lead + r.seen * k); if p < r.x - 0.01 || p > r.x + r.own + 0.01 { return false } }
            return true
        }
        check("보이는 때는 막대 안에", holds(t) && holds(far) && t.place(0) == 0 && abs(t.place(10) - own) < 0.01 && far.place(300) < far.x, "")
        mouse(.leftMouseDown, 12 + own - 20, foot); await nap(30); mouse(.leftMouseUp, 12 + own - 20, foot); for _ in 0..<SelfTest.patient(50) where m.ruler(all).lead <= 6.5 { await nap(20) }; check("막대 밖을 누르면 그리로", m.ruler(all).lead > 6.5 && abs(m.reach.scale - 4) < 0.01, "\(m.ruler(all).lead)")
        let far2 = m.ruler(all).lead; m.sought = false; m.chase(m.time - 0.2, m.time, all); let stayed = m.ruler(all).lead == far2
        m.sought = true; m.chase(m.time - 0.2, m.time, all); check("멈춘 뒤 늦게 온 때는 줄을 끌어오지 않음", stayed && m.ruler(all).shows(m.reel.joined(m.time)) && !m.sought, "\(far2) \(m.ruler(all).lead)"); m.reach.lead = far2
        // 막대를 끌기: 가운데는 옮기고, 끝은 늘리고 줄인다
        func drag(_ from: CGFloat, _ to: CGFloat, end: Bool = true) async { mouse(.leftMouseDown, 12 + from, foot); await nap(20); for i in 1...5 { mouse(.leftMouseDragged, 12 + from + (to - from) * CGFloat(i) / 5, foot); await nap(16) }; if end { mouse(.leftMouseUp, 12 + to, foot); await nap(60) } }
        m.stretch(to: 4, at: 300, all); m.reach.lead = 3; await nap(100); let s0 = m.rail(own)
        await drag(s0.x + s0.own / 2, s0.x + s0.own / 2 + 60); let s1 = m.rail(own); check("가운데를 끌면 옆으로만", abs(s1.x - s0.x - 60) < 1 && abs(s1.seen - s0.seen) < 1e-6, "\(s0.x) → \(s1.x)")
        await drag(s1.x + s1.own - 3, s1.x + s1.own - 43); let s2 = m.rail(own); check("오른쪽 끝을 좁히면 더 크게", abs(s2.own - s1.own + 40) < 1 && abs(s2.x - s1.x) < 1 && m.reach.scale > 4.5, "\(s1.own) → \(s2.own), \(m.reach.scale)배"); snap("rail")
        await drag(s2.x + 3, s2.x - 77); let s3 = m.rail(own); check("왼쪽 끝을 넓히면 더 넓게", abs(s3.own - s2.own - 80) < 1 && abs(s3.x + s3.own - s2.x - s2.own) < 1, "\(s2.own) → \(s3.own)")
        await drag(s3.x + s3.own - 3, 0); check("끝까지 좁혀도 한계까지만", abs(m.reach.scale - m.furthest(all)) < 0.01, "\(m.reach.scale)")
        m.look(from: 0, seen: 5); await nap(100); let s4 = m.rail(own); await drag(s4.own - 3, own + 30, end: false); let wide = m.reach.stretched
        mouse(.leftMouseDragged, 12 + s4.own - 3, foot); await nap(40); let back = m.reach.scale; mouse(.leftMouseUp, 12 + s4.own - 3, foot); await nap(60); check("다 넓히면 전체, 놓기 전에는 되돌릴 수 있음", !wide && abs(back - 2) < 0.02, "\(wide) \(back)")
        // + 아래의 단추
        m.stretch(to: 1, at: 0, all); m.seek(5); await nap(400); let key = all + 10 + JoinButton.width / 2, keyY = film + 24 - 48 - 8 - TimeRule.room - 8 - FoldButton.height / 2
        mouse(.leftMouseDown, key, keyY); await nap(30); mouse(.leftMouseUp, key, keyY); await nap(500); let one3 = m.reach.scale, seen5 = m.ruler(all).shows(5); mouse(.leftMouseDown, key, keyY); await nap(30); mouse(.leftMouseUp, key, keyY); await nap(500)
        check("단추 하나로 늘리고 돌아옴", abs(one3 - 3) < 0.01 && seen5 && !m.reach.stretched, "\(one3)")
        m.stretch(to: 4, at: 300, all); await nap(100)

        await keys(m, w, check)
        // 지워서 짧아지면 빈 곳을 보여 주지 않는다
        m.seek(3); m.split(); m.seek(6); m.split(); m.removeClip(m.reel.clips[1].id); await nap(400); m.reach.lead = 7.5; await nap(100); let short = m.ruler(m.stripWidth); check("짧아지면 끝을 맞춰 당겨 옴", abs(short.x(m.reel.total) - (m.stripWidth - 12)) < 1, "\(short)"); m.undo(); m.undo(); m.undo(); m.open(nil)

        // 가장 많이 늘리고 밝은 창과 좁은 창
        await nap(400); m.seek(5.3); await nap(200); m.stretch(to: 1e6, at: m.ruler(all).x(5.3), all); await nap(900); snap("most"); w.appearance = NSAppearance(named: .aqua); m.stretch(to: 3, at: 300, all); await nap(600); snap("light")
        let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "0", charactersIgnoringModifiers: "0", isARepeat: false, keyCode: 29)!
        _ = w.performKeyEquivalent(with: k); await nap(400); check("⌘0이면 전체", !m.reach.stretched, "")
        w.setContentSize(CGSize(width: MovieEditor.narrowest, height: 560)); m.stretch(to: 4, at: 200, m.stripWidth); await nap(700); snap("narrow")
        // 처음 열리는 크기
        let mac = CGSize(width: 1710, height: 1073), air = CGSize(width: 1440, height: 860), full = MovieEditor.opening(CGSize(width: 3420, height: 2224), in: mac, kept: nil), low = MovieEditor.opening(CGSize(width: 3420, height: 2224), in: air, kept: nil)
        let small = MovieEditor.opening(CGSize(width: 300, height: 200), in: mac, kept: nil), tall = MovieEditor.opening(CGSize(width: 1000, height: 3000), in: mac, kept: nil), kept = MovieEditor.opening(CGSize(width: 300, height: 200), in: air, kept: CGSize(width: 1600, height: 700))
        check("처음 창 크기", full.height == 750 + MovieEditor.chrome && full.width > 1150 && [full, tall].allSatisfy { $0.width + PanelSize.width <= mac.width && $0.height <= mac.height } && low.width + PanelSize.width <= air.width && low.height <= air.height && small == CGSize(width: 720, height: 404) && kept == CGSize(width: 1416, height: 700), "\(full) \(low) \(small) \(tall) \(kept)")
        // 긴 영상에서도 그릴 것은 화면만큼이다
        let long = Ruler(width: 800, grip: 12, per: 600 / 96000, lead: 300), cut = long.cut(long.x(0), long.x(600))
        check("긴 칸도 보이는 만큼만 그림", cut?.x == -16 && cut?.w == 832 && long.cut(long.x(0), long.x(100)) == nil, "")
    }
    /// 화살표 키.
    private static func keys(_ m: MovieModel, _ w: NSWindow, _ check: (String, Bool, String) -> Void) async {
        func key(_ code: UInt16, _ f: NSEvent.ModifierFlags = []) async {
            let c = String(UnicodeScalar([123: 0xF702, 124: 0xF703, 125: 0xF701, 126: 0xF700][Int(code)]!)!)
            _ = m.arrow(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f.union([.numericPad, .function]), timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(60)
        }
        m.dropPick(); m.seek(2); await nap(200); let b = m.beat
        await key(124); await key(124); let two = m.time; await key(123); let one = m.time; m.seek(2 + b * 0.4); await nap(60); await key(124); let up = m.time
        check("← → 는 한 장면씩", abs(two - 2 - b * 2) < 1e-6 && abs(one - 2 - b) < 1e-6 && abs(up - 2 - b) < 1e-6, "\(b) \(two) \(one) \(up)")
        m.seek(2); await nap(60); await key(124, .shift); let s1 = m.time; for _ in 0..<5 { await key(123, .shift) }; check("⇧는 1초씩, 처음에서 멈춤", abs(s1 - 3) < 1e-6 && m.time == 0, "\(s1) \(m.time)")
        let want = m.stops; var seen: [Double] = [m.time]; for _ in 0..<want.count { await key(125) ; seen.append(m.reel.joined(m.time)) }
        check("↓는 클릭한 때와 줌을 차례로", zip(want, seen).allSatisfy { abs($0 - $1) < 0.01 } && want.contains(2.5) && want.contains(7) && want.first == 0 && want.last == 10 && want.count >= 5, "\(want) \(seen)")
        await key(126); check("↑는 되짚어 감", abs(m.time - want[want.count - 2]) < 0.01, "\(m.time)"); check("옮긴 자리가 보임", m.ruler(m.stripWidth).shows(m.reel.joined(m.time)), "")
        let e = m.effects[0], z = m.zooms[0], n = m.done.count
        await key(124, .option); check("고르지 않았으면 ⌥→는 아무 일 없음", m.done.count == n && m.effects[0] == e, "")
        m.pickedEffect = e.id; for _ in 0..<3 { await key(124, .option) }
        check("⌥→는 고른 효과음을 한 장면씩, 취소는 한 번에", abs(m.effects[0].at - e.at - b * 3) < 1e-6 && m.done.count == n + 1, "\(m.effects[0].at - e.at)"); m.undo(); check("효과음 자리가 돌아옴", m.effects[0].at == e.at && m.done.count == n, "")
        m.picked = z.id; await key(123, [.option, .shift]); check("⌥⇧←는 고른 줌을 1초", abs(m.zooms[0].start - max(0, z.start - 1)) < 1e-6, "\(z.start) → \(m.zooms[0].start)"); m.undo(); m.dropPick()
        m.open(nil); await nap(400)
    }
    /// 10분짜리 영상을 끝까지 늘려 밀어도 가벼운지.
    private static func long(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let base = AVURLAsset(url: dir.appendingPathComponent("stretch.mov")), url = dir.appendingPathComponent("stretch-long.mov"), all = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1))
        let film = AVMutableComposition(), track = film.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!, one = try await base.loadTracks(withMediaType: .video)[0]
        for i in 0..<60 { try track.insertTimeRange(all, of: one, at: CMTime(value: Int64(i) * 10, timescale: 1)) }
        try? FileManager.default.removeItem(at: url)
        let x = AVAssetExportSession(asset: film, presetName: AVAssetExportPresetPassthrough)!; x.outputURL = url; x.outputFileType = .mov; await x.export(); if let e = x.error { throw e }
        guard let m = await MovieModel.load(url) else { check("긴 영상", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.orderFrontRegardless(); defer { w.close(); m.close() }
        await nap(600); m.setZoom(true); for i in 0..<20 { m.edit { m.addZoom(at: Double(i) * 30 + 5) } }; m.dropPick(); m.open(nil); await nap(500)
        let all2 = m.stripWidth; m.stretch(to: 1e6, at: all2 / 2, all2); for _ in 0..<SelfTest.patient(60) where (m.closeups[m.cells]?.count ?? 0) < 6 { await nap(50) }
        check("10분 영상도 1초가 240pt까지, 그림도 나옴", abs(1 / m.ruler(all2).per - 240) < 1 && (m.closeups[m.cells]?.count ?? 0) >= 6, "\(m.reach.scale)배, \(m.closeups[m.cells]?.count ?? 0)장")
        m.stretch(to: 1, at: 0, all2); m.stretchIn(); await nap(400); check("긴 영상은 단추 한 번에 30초쯤", abs(m.rail(all2 - 24).seen - 30) < 0.5, "\(m.rail(all2 - 24).seen)"); m.stretch(to: 1e6, at: all2 / 2, all2); await nap(100)
        var took: [Double] = []; for _ in 0..<60 { let t = CACurrentMediaTime(); m.slide(40, all2); host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); CATransaction.flush(); took.append((CACurrentMediaTime() - t) * 1000); await nap(4) }
        took.sort(); check("밀 때 한 장면에 드는 시간", took[30] < SelfTest.slack(12), String(format: "가운데값 %.1fms, 느린 쪽 %.1fms", took[30], took[56])); await nap(700)
        EditorTest.snapshot(host, dir.appendingPathComponent("stretch-long.png"))
    }
}
