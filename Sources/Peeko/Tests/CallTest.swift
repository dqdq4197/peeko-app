@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 말풍선과 번호 단계.
@MainActor
enum CallTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("call-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults }
        sums(dir, check)
        let url = dir.appendingPathComponent("call.mov")
        do { try await DemoFilm.make(url); try await work(url, dir, check); try await window(url, dir, check) } catch { check("말풍선", false, "\(error)") }
    }
    private static func note(_ s: String, _ t: NoteTip, step: Bool = false) -> Note { Note(start: 0, end: 3, text: s, style: .call, tip: t, step: step) }

    private static func sums(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let card = CGSize(width: 1600, height: 1000), all = CGRect(origin: .zero, size: card), u = NoteArt.unit(card)
        var bad: [String] = []
        for c in [card, CGSize(width: 560, height: 1000), CGSize(width: 300, height: 200)] { for z in [0.5, 1, 2.5] { for x in stride(from: 0.0, through: 1, by: 0.125) { for y in stride(from: 0.0, through: 1, by: 0.125) {
            var n = note("주문을 누르면 자세히 보여요", NoteTip(x: x, y: y), step: true); n.size = z
            let a = NoteArt(n, card: c, step: 12), t = a.settle(n.tip!, [.unit]), q = t.point(.unit, c), s = a.seat(t, q, sides: [t.side]), f = a.shape(s.rect, s.side, q)
            if !CGRect(origin: .zero, size: c).insetBy(dx: -1, dy: -1).contains(s.rect) || f.body.isEmpty || f.bounds.width > c.width * 1.6 || z == 1 && c == card && s.rect.contains(q) { bad.append("\(c) \(z) \(x) \(y) \(s)") }
        } } } }
        check("어디를 가리켜도 상자가 화면 안에", bad.isEmpty, bad.prefix(3).joined(separator: "\n"))
        let n = note("주문을 누르면 자세히 보여요", NoteTip(x: 0.5, y: 0.5)), a = NoteArt(n, card: card), q = CGPoint(x: 800, y: 500), near = a.seat(n.tip!, q)
        let f = a.shape(near.rect, near.side, q)
        check("가까우면 작은 꼬리", near.side == .above && f.line == nil && f.far == 0 && f.body.boundingBoxOfPath.maxY > near.rect.maxY + u && f.body.boundingBoxOfPath.maxY < q.y, "\(near) \(f.body.boundingBoxOfPath)")
        var far = n.tip!; far.gap = 16; far.slide = 24; let l = a.seat(far, q), g = a.shape(l.rect, l.side, q)
        check("멀면 가는 선", g.line != nil && g.far == 1 && g.dot != nil && abs(g.body.boundingBoxOfPath.maxY - l.rect.maxY) < 0.5 && abs(g.radius - l.rect.height / 2) < 1, "\(g.far) \(g.radius)")
        // 끌어다 놓은 자리와 다시 계산한 자리가 같아야 상자가 손에서 미끄러지지 않는다.
        var slip = 0.0
        for x in stride(from: 100.0, to: 1100, by: 130) { for y in stride(from: 60.0, to: 900, by: 90) {
            let r = CGRect(x: x, y: y, width: a.box.width, height: a.box.height), t = a.tip(n.tip!, r, q); if t.glued || t.slide == 0 || r.insetBy(dx: -u * 6, dy: -u * 6).contains(q) { continue }
            let b = a.seat(t, q, sides: [t.side]).rect; slip = max(slip, hypot(b.minX - r.minX, b.minY - r.minY))
        } }
        check("놓은 자리에 그대로 있음", slip < 1.5, "\(slip)")
        // 가까이에서 멀리까지 끄는 동안 모양이 튀지 않는다.
        var jump = 0.0, last: NoteShape?
        for i in 0..<300 { var t = n.tip!; t.gap = NoteTip.Side.above.near + Double(i) * 0.05; let r = a.seat(t, q).rect, s = a.shape(r, .above, q); if let p = last { jump = max(jump, abs(s.radius - p.radius) / u, abs(s.far - p.far) * 3) }; last = s }
        check("꼬리에서 선으로 이어지며 바뀜", jump < 0.2 && last?.far == 1, "\(jump)")
        // 화면이 다가가는 동안 상자가 다른 쪽으로 넘어가지 않는다.
        let views = (0...20).map { i -> CGRect in let w = 1 - Double(i) * 0.025; return CGRect(x: (1 - w) * 0.5, y: 0, width: w, height: w) }, top = NoteTip(x: 0.5, y: 0.13), side = a.settle(top, [views[0], views[10], views[20]])
        check("줌 때에는 한쪽에 머묾", views.allSatisfy { a.seat(side, side.point($0, card), sides: [side.side]).side == side.side } && side.side == .below, "\(side.side)")
        let edge = NoteTip(x: 0.98, y: 0.3), e = a.settle(edge, [.unit]), ep = e.point(.unit, card); check("화면 끝에서는 곧은 꼬리가 되는 쪽", e.side == .left && a.shape(a.seat(e, ep, sides: [e.side]).rect, e.side, ep).line == nil, "\(e.side)")
        check("화면 밖을 가리키면 상자만", a.shape(near.rect, .above, CGPoint(x: -200, y: 500)).body.boundingBoxOfPath.width <= near.rect.width + 1, "")
        let b = NoteArt(note("", NoteTip(), step: true), card: card, step: 3), c = NoteArt(note("설명", NoteTip(), step: true), card: card, step: 3), d = NoteArt(note("설명", NoteTip()), card: card)
        check("번호만 있으면 작은 동그라미", b.box.width == b.box.height && c.box.width > d.box.width + c.badge * 0.7, "\(b.box) \(c.box) \(d.box)")
        let kept = Note.checked([note("", NoteTip(), step: true), Note(start: 4, end: 5, text: "가", style: .call, tip: NoteTip(x: 9, y: .nan)), Note(start: 6, end: 7, text: "나", style: .call)], 10)
        check("빈 번호는 남고 깨진 곳은 고침", kept.count == 3 && kept.allSatisfy { $0.tip?.checked != nil }, "\(kept.count)")
        // 앞 버전에서 저장한 글도 그대로 읽는다.
        let old = #"{"id":"5F7A2C1E-0000-4000-8000-000000000001","start":1,"end":2,"text":"옛 글","style":"pill","size":1,"x":0.5,"y":1}"#
        check("앞 버전의 글도 열림", (try? JSONDecoder().decode(Note.self, from: Data(old.utf8)))?.text == "옛 글", "")
        // 눈으로 볼 그림
        let k = Renderer.bitmap(1600, 1000)!; k.setFillColor(CGColor(gray: 0.95, alpha: 1)); k.fill(all)
        for i in 0..<14 { k.setFillColor(CGColor(gray: i % 2 == 0 ? 1 : 0.86, alpha: 1)); k.fill(CGRect(x: 0, y: i * 72, width: 1600, height: 71)); k.setFillColor(CGColor(srgbRed: 0.6, green: 0.35, blue: CGFloat(i) / 14, alpha: 1)); k.fill(CGRect(x: 60 + i * 100, y: i * 72 + 20, width: 170, height: 24)) }
        var from = NoteTip(x: 0.2, y: 0.88, side: .right); from.gap = 14; from.slide = -16; from.own = true
        var up = NoteTip(x: 0.62, y: 0.9); up.gap = 24; up.own = true
        let show = [note("주문을 누르면 자세히 보여요", NoteTip(x: 0.2, y: 0.3)), note("왼쪽을 봐 주세요", NoteTip(x: 0.5, y: 0.35, side: .right, gap: NoteTip.Side.right.near, own: true)), note("보냄으로 바꾸면 끝", NoteTip(x: 0.85, y: 0.05), step: true), note("", NoteTip(x: 0.62, y: 0.6), step: true), note("⌘C로 복사하고\n옆에 붙입니다", NoteTip(x: 0.85, y: 0.62), step: true), note("멀리 둔 설명", from, step: true), note("위에 둔 설명", up)]
        for s in show { NoteFilm([s], card: card, space: CGColorSpace(name: CGColorSpace.sRGB)!)?.paint(1.5, at: all, k) }
        if let i = k.makeImage() { try? Library.writePNG(i, to: dir.appendingPathComponent("call-art.png"), scale: 1) }
    }

    private static func work(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url), !m.clicks.isEmpty else { check("클릭이 담긴 영상", false, ""); return }
        let clean = m.done.count, c = m.clicks[0]
        m.seek(max(0, c.t - 0.3)); m.insertNote(); m.type("여기"); m.setNote(.call); m.finishWriting()
        check("그 무렵 클릭한 곳을 가리킴", m.notes[0].tip.map { $0.x == c.x && $0.y == c.y } == true && m.nearClick == nil, "\(c) \(String(describing: m.notes[0].tip))")
        m.changeNote { $0.tip?.x = 0.9 }; let off = m.nearClick != nil; m.aimClick(); check("클릭한 곳으로 되돌리기", off && m.notes[0].tip?.x == c.x, "")
        while m.done.count > clean { m.undo() }
        let gaps = m.stepGaps; m.numberClicks(); m.finishWriting()
        let empty = m.notes[0].id, at = m.done.count, had = m.notes
        func bare(_ change: () -> Void) -> Bool { m.pickNote(empty); change(); return m.writing == empty && m.notes.contains { $0.id == empty && $0.blank } }
        let opens = bare { m.changeNote { $0.step = false } }; m.finishWriting(); let gone = m.notes.count == had.count - 1; m.undo(); let backs = m.notes == had && m.done.count == at
        let types = bare { m.changeNote { $0.step = false } }; m.type("글만"); m.finishWriting()
        let words = m.notes.first { $0.id == empty }.map { $0.text == "글만" && !$0.numbered } == true && m.done.count == at + 1; m.changeNote { $0.step = true }; let on = m.steps[empty] == 1; m.undo(); m.undo()
        check("글이 없는 번호도 끌 수 있음", opens && gone && backs && types && words && on && m.notes == had, "\(opens) \(gone) \(backs) \(types) \(words) \(on)")
        let shaped = bare { m.setNote(.pill) }; m.finishWriting(); check("모양을 바꿔도 안 보이는 글이 남지 않음", shaped && !m.notes.contains(where: \.blank) && m.notes.count == had.count - 1, "\(shaped)"); m.undo()
        m.write(m.notes[0].id)
        check("클릭마다 번호가 생김", gaps.count >= 2 && m.notes.count == gaps.count && m.steps.values.sorted() == Array(1...gaps.count) && m.writing == m.notes[0].id, "클릭 \(m.clicks.map(\.t)) 자리 \(gaps.map { [$0.start, $0.end] })")
        check("클릭하는 순간에 보임", zip(m.notes, gaps).allSatisfy { n, g in m.joined(n).start <= m.reel.joined(g.click.t) + 0.01 && m.joined(n).end > m.reel.joined(g.click.t) }, "")
        m.type("첫째"); m.writeNext(1); check("Tab으로 다음 번호", m.writing == m.notes[1].id && m.notes[0].text == "첫째" && m.note(at: m.reel.joined(m.time))?.id == m.notes[1].id, "\(m.time)")
        m.writeNext(-1); check("⇧Tab으로 앞 번호", m.writing == m.notes[0].id, ""); m.finishWriting()
        check("안 쓴 번호도 남음", m.notes.count == gaps.count && m.stepGaps.isEmpty, "\(m.stepGaps.count)")
        check("파일에 남음", MovieNote.work(url, duration: 14)?.notes == m.notes, "")
        let second = m.notes[1].id; m.pickNote(m.notes[0].id); m.removeNote(); check("지우면 번호를 다시 매김", m.steps[second] == 1, ""); m.undo()
        m.pickNote(m.notes[0].id); m.setNote(.pill); check("다른 모양에는 번호가 없음", m.steps[second] == 1 && m.steps.count == gaps.count - 1, ""); m.undo()
        // 저장한 영상에서 가리키는 곳이 줌을 따라가는지
        while m.done.count > clean { m.undo() }
        m.seek(3); m.insertNote(); m.type("줌"); m.setNote(.call); m.finishWriting(); m.changeNote { $0.start = 3; $0.end = 6; $0.tip = NoteTip(x: 0.4, y: 0.5) }
        m.edit { m.zoomOn = true; m.zooms = [Zoom(start: 4.2, end: 8, scale: 2, stops: [.init(t: 4.2, x: 0.4, y: 0.4)])] }
        let out = try await m.export(); defer { if out != url { try? FileManager.default.removeItem(at: out) } }
        for (t, name) in [(3.8, "그대로"), (5.6, "줌")] {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: out)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, size = CGSize(width: i.width, height: i.height); try? Library.writePNG(i, to: dir.appendingPathComponent("call-out-\(name).png"), scale: 1)
            let a = NoteArt(m.notes[0], card: size), tip = a.settle(m.notes[0].tip!, m.views(m.notes[0])), q = tip.point(m.view(m.reel.joined(t)), size), r = a.seat(tip, q, sides: [tip.side]).rect
            let p = EditorTest.pixel(i, Int(r.minX + a.font * 0.5), i.height - 1 - Int(r.midY)); check("저장한 영상의 자리 (\(name))", p[0] < 140, "\(r) \(p)")
        }
        let gif = dir.appendingPathComponent("call.gif"); var short = Trim(duration: 14); short.setStart(5.4); short.setEnd(5.8)
        let card = CGSize(width: 960, height: 600); try await GIF.convert(url, to: gif, trim: short, zooms: m.joinedZooms, pointer: nil, notes: m.noteFilm(card: card, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 2, nil)!, a = NoteArt(m.notes[0], card: card), tip = a.settle(m.notes[0].tip!, m.views(m.notes[0])), r = a.seat(tip, tip.point(m.view(5.57), card), sides: [tip.side]).rect, p = EditorTest.pixel(i, Int(r.minX + a.font * 0.5), i.height - 1 - Int(r.midY))
        check("GIF에도 같은 자리", p[0] < 150, "\(i.width)×\(i.height) \(r) \(p)")
        while m.done.count > clean { m.undo() }; m.close()
    }

    private static func window(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("말풍선 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close() }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("call-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        await nap(700)
        guard let s = find(host, MovieStage.Screen.self) else { check("영상 자리", false, ""); return }
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { s.tick(); await nap(16) } }
        func drag(_ a: CGPoint, _ b: CGPoint, _ mid: String? = nil) async {
            mouse(.leftMouseDown, s.convert(a, to: nil)); for i in 1...10 { let k = CGFloat(i) / 10; mouse(.leftMouseDragged, s.convert(CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), to: nil)); await run(16) }
            if let mid { snap(mid) }; mouse(.leftMouseUp, s.convert(b, to: nil)); await run(150)
        }
        m.follow(.note); await run(500); snap("idle")
        m.numberClicks(); await run(400); snap("empty"); 
        if let k = find(host, NSSwitch.self) {
            // 글이 없는 번호에서도 스위치가 눌리고, 보이는 상태가 따라온다.
            let first = k.state == .on && k.isEnabled, id = m.notes[0].id
            m.finishWriting(); m.pickNote(id); await run(200)
            func press() async { guard let k = find(host, NSSwitch.self) else { return }; k.performClick(nil); await run(400) }
            await press(); let k1 = find(host, NSSwitch.self)?.state, off = m.steps[id] == nil && m.writing == id && find(host, NotePen.self) != nil; snap("unnumbered")
            await press(); let k2 = find(host, NSSwitch.self)?.state
            check("번호 스위치가 켜지고 꺼짐", first && off && k1 == .off && k2 == .on && m.steps[id] == 1, "\(first) \(off) \(String(describing: k1?.rawValue)) \(String(describing: k2?.rawValue)) \(m.steps.count)")
        } else { check("번호 스위치가 켜지고 꺼짐", false, "스위치를 못 찾음") }
        guard let pen = find(host, NotePen.self) else { check("첫 번호 글상자", false, ""); return }
        pen.insertText("주문을 누르면 자세히", replacementRange: pen.selectedRange()); await run(200); snap("typing"); let typed = s.noteSpot!
        pen.doCommand(by: #selector(NSResponder.insertTab(_:))); await run(400)
        check("창에서 Tab으로 다음 번호", m.writing == m.notes[1].id && find(host, NotePen.self) != nil && find(host, NotePen.self) !== pen, ""); m.type("다음"); m.finishWriting()
        m.pickNote(m.notes[0].id); await run(500); snap("glued"); let r = s.noteSpot!
        check("마쳐도 상자가 튀지 않음", abs(r.midX - typed.midX) < 3 && abs(r.midY - typed.midY) < 3, "\(typed) \(r)")
        let q0 = m.notes[0].tip!, steps = m.done.count, room = s.room, q = CGPoint(x: room.minX + q0.x * room.width, y: room.maxY - q0.y * room.height)
        // 상자를 멀리
        let to = CGPoint(x: room.midX + (q.x < room.midX ? 1 : -1) * room.width * 0.2, y: q.y < room.midY ? room.maxY - 70 : room.minY + 70)
        await drag(CGPoint(x: r.midX, y: r.midY), to, "far"); let r1 = s.noteSpot!, t1 = m.notes[0].tip!
        check("상자를 끌면 손을 따라가고 가리키는 곳은 그대로", abs(r1.midX - to.x) < 4 && abs(r1.midY - to.y) < 4 && t1.x == q0.x && t1.y == q0.y && !t1.glued && t1.own && m.done.count == steps + 1 && m.writing == nil, "\(r1) \(to) \(t1)")
        // 떨어뜨려 둔 뒤에는 점만
        let v = m.view(m.reel.joined(m.time)); check("줌이 없는 때", v == .unit, "\(v)")
        let q2 = CGPoint(x: q.x + 60, y: q.y - 30); let words = find(host, NoteStage.self)!; func knob() -> CGPoint { s.convert(words.knob!, from: words) }; let k = knob(); await drag(k, CGPoint(x: k.x + 60, y: k.y - 30), "pin"); let r2 = s.noteSpot!, t2 = m.notes[0].tip!
        check("점을 끌면 가리킬 곳만 바뀜", abs(t2.x - q0.x - 60 / room.width) < 0.005 && abs(t2.y - q0.y - 30 / room.height) < 0.005 && abs(r2.midX - r1.midX) < 3 && abs(r2.midY - r1.midY) < 3 && m.done.count == steps + 2, "\(t2) \(r1) \(r2)")
        // 다시 가까이
        let u = NoteArt.unit(room.size); await drag(CGPoint(x: r2.midX, y: r2.midY), CGPoint(x: q2.x + 3, y: q2.y - CGFloat(NoteTip.Side.below.near) * u - r2.height / 2 - 4), "back"); let t3 = m.notes[0].tip!
        check("가까이 가져오면 꼬리로 붙음", t3.glued && t3.side == .below && t3.slide == 0, "\(t3)")
        let r3 = s.noteSpot!; await drag(knob(), CGPoint(x: knob().x + 40, y: knob().y)); check("붙은 상자는 점을 따라옴", abs(s.noteSpot!.midX - r3.midX - 40) < 3 && m.notes[0].tip!.glued, "\(r3) \(s.noteSpot!)")
        let chose = words.chose, still = s.noteSpot!; await run(500); let calm = words.chose == chose && s.noteSpot == still
        m.changeNote { $0.tip?.x -= 0.02 }; await run(100); let moved = words.chose > chose && abs(s.noteSpot!.midX - still.midX + 0.02 * room.width) < 3; m.undo(); await run(100)
        check("가만히 있으면 말풍선을 다시 고르지 않고 옮기면 따라감", calm && moved && s.noteSpot == still, "\(chose) \(words.chose) \(calm) \(moved)")
        let r4 = s.noteSpot!; mouse(.leftMouseDown, s.convert(CGPoint(x: r4.midX, y: r4.midY), to: nil)); mouse(.leftMouseUp, s.convert(CGPoint(x: r4.midX, y: r4.midY), to: nil)); await run(200)
        check("상자를 누르면 고침", m.writing == m.notes[0].id, ""); m.finishWriting()
        m.stretchNote(1.6); await run(200); snap("big"); let r5 = s.noteSpot!; check("키워도 가리키는 곳에 붙어 있음", abs(r5.maxY - r4.maxY) < 2 && r5.width > r4.width * 1.4, "\(r4) \(r5)"); m.undo()
        m.edit { m.zoomOn = true; let n = m.notes[0]; m.zooms = [Zoom(start: max(0, n.start - 0.5), end: n.end + 1.5, scale: 2, stops: [.init(t: max(0, n.start - 0.5), x: n.tip!.x, y: n.tip!.y)])] }; m.seek(m.notes[0].end - 0.3); await run(900); snap("zoom")
        check("다가가도 글 크기는 그대로", abs(s.noteSpot!.width - r4.width) < 2, "\(s.noteSpot!) \(r4)")
        w.appearance = NSAppearance(named: .aqua); m.dropPick(); await run(400); snap("light"); m.close()
    }
}
