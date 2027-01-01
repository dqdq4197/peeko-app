@testable import PeekoCore
import AppKit
import PDFKit

/// 편집 창의 자리와 크기 기억, 그리고 인쇄.
@MainActor
enum SeatTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-seat-\(getpid())", d = UserDefaults.box(suite), was = Editor.store
        Editor.store = d; defer { Editor.store = was; d.removePersistentDomain(forName: suite) }
        sums(check); await watch(d, check); desks(dir, d, check); await real(dir, check, "")
        // 도구 줄이 겨우 들어가는 작은 화면. 스테이지 매니저가 왼쪽 끝의 창을 밀어내므로 오른쪽에 둔다.
        let v = NSScreen.main!.visibleFrame; d.removeObject(forKey: AnnotateWindow.seatKey)
        WindowSeat.trial = [CGRect(x: v.maxX - min(1024, v.width), y: v.minY, width: min(1024, v.width), height: min(700, v.height))]; await real(dir, check, " (작은 화면)"); WindowSeat.trial = nil
        print(dir, check)
    }

    private static func sums(_ check: (String, Bool, String) -> Void) {
        typealias K = WindowSeat.Kept
        let a = CGRect(x: 0, y: 0, width: 1440, height: 860), b = CGRect(x: 1440, y: 100, width: 1920, height: 1050), s = CGSize(width: 1000, height: 600)
        check("예전에 기억한 크기도 읽음", K([1300, 700]) == K(size: CGSize(width: 1300, height: 700)) && K([0, 0, 5, 9]) == K(corner: CGPoint(x: 5, y: 9)) && K(nil) == K() && K([1, 2, 3]) == K() && K([.nan, 1]) == K() && K(K(size: s, corner: .zero).raw) == K(size: s, corner: .zero), "")
        let at = { (x: CGFloat, y: CGFloat, z: [CGRect]) in WindowSeat.frame(s, K(corner: CGPoint(x: x, y: y)), z) }
        check("기억한 자리에 놓음", at(100, 800, [a, b]) == CGRect(x: 100, y: 200, width: 1000, height: 600) && at(1600, 1000, [a, b]) == CGRect(x: 1600, y: 400, width: 1000, height: 600), "\(String(describing: at(100, 800, [a, b])))")
        let edge = at(900, 300, [a]), huge = WindowSeat.frame(CGSize(width: 3000, height: 2000), K(corner: CGPoint(x: 50, y: 800)), [a])
        check("화면 밖으로 나가지 않음", edge == CGRect(x: 440, y: 0, width: 1000, height: 600) && huge == a, "\(String(describing: edge)) \(String(describing: huge))")
        let g = { (x: CGFloat, y: CGFloat) in WindowSeat.graspable(CGRect(origin: CGPoint(x: x, y: y - s.height), size: s), [a]) }
        check("제목 막대를 잡을 수 있을 때만 그 자리에 둠", g(a.minX - s.width + 200, a.maxY - 100) && !g(a.minX - s.width + 50, a.maxY - 100) && !g(a.minX, a.maxY + 25) && !g(a.maxX + 5, a.maxY) && g(a.minX, a.maxY), "")
        check("없어진 모니터의 자리는 쓰지 않음", at(1600, 1000, [a]) == nil && WindowSeat.frame(s, K(size: s), [a]) == nil, "")
        let auto = AnnotateWindow.opening(CGSize(width: 300, height: 200), in: a.size, kept: nil), own = AnnotateWindow.opening(CGSize(width: 300, height: 200), in: a.size, kept: CGSize(width: 1200, height: 700)), big = AnnotateWindow.opening(CGSize(width: 9000, height: 9000), in: a.size, kept: CGSize(width: 2500, height: 1400))
        let held = AnnotateWindow.opening(CGSize(width: 9000, height: 9000), in: a.size, kept: CGSize(width: 1200, height: 700)), half = AnnotateWindow.opening(CGSize(width: 9000, height: 9000), in: a.size, kept: CGSize(width: 1200, height: 0))
        check("이미지 창은 이미지에 맞춰 열고 정한 크기를 넘지 않음", auto == CGSize(width: 1040, height: 520) && own == auto && big == a.size && held == CGSize(width: 1200, height: 700) && half == CGSize(width: 1200, height: 860 * 0.85), "\(auto) \(own) \(big) \(held) \(half)")
        // 큰 이미지(3000x2000)와 작은 이미지(360x360)의 창을 끌어 바꿨을 때
        let wide = CGSize(width: 3000, height: 2000), tiny = CGSize(width: 360, height: 360), was = CGSize(width: 1224, height: 731)
        let l = { (k: CGSize?, now: CGSize, need: CGSize) in WindowSeat.limit(k, from: was, to: now, need: need) }, low = CGSize(width: 1100, height: 600), tall = CGSize(width: 1400, height: 800)
        check("큰 이미지의 창 크기는 한도로 기억함", l(nil, low, wide) == low && l(low, tall, wide) == tall && l(nil, CGSize(width: 1100, height: was.height), wide) == CGSize(width: 1100, height: 0), "")
        check("작은 이미지의 창을 바꿔도 다음 큰 이미지가 작아지지 않음", l(nil, low, tiny) == nil && l(tall, low, tiny) == tall && l(low, tall, CGSize(width: 1300, height: 700)) == tall, "")
        let there = { (x: CGFloat, y: CGFloat, z: CGRect) in WindowSeat.frame(s, K(corner: CGPoint(x: x, y: y)), [a, b], on: z) }
        // 왼쪽 위 모서리만 a에 있고 거의 b에 있는 창
        let over = there(1340, 1000, b), less = there(700, 800, b)
        check("두 모니터에 걸친 창은 더 많이 있던 쪽으로 봄", over == CGRect(x: 1440, y: 400, width: 1000, height: 600) && less.map { $0.minX > 2300 && $0.maxX <= b.maxX } == true, "\(String(describing: over)) \(String(describing: less))")
        check("다른 모니터에서도 같은 쪽에 놓음", there(100, 800, a) == at(100, 800, [a, b]) && there(0, 860, b) == CGRect(x: 1440, y: 550, width: 1000, height: 600) && there(1440 + 960, 100 + 525, a) == CGRect(x: 440, y: 0, width: 1000, height: 600) && there(9000, 0, a) == nil, "\(String(describing: there(0, 860, b))) \(String(describing: there(2400, 625, a)))")
    }

    /// 모니터가 여럿이면 포인터가 있는 곳에 여는지.
    private static func desks(_ dir: URL, _ d: UserDefaults, _ check: (String, Bool, String) -> Void) {
        let look = WindowSeat.locate; defer { WindowSeat.trial = nil; WindowSeat.locate = look; d.removeObject(forKey: AnnotateWindow.seatKey) }
        let here = WindowSeat.desk, v = NSScreen.main!.visibleFrame, far = CGRect(x: v.maxX + 4000, y: 0, width: 1920, height: 1050); var p = CGPoint(x: far.midX, y: far.midY)
        check("지금 화면은 모니터 가운데 하나", NSScreen.screens.contains { $0.visibleFrame == here }, "\(here)")
        WindowSeat.trial = [v, far]; WindowSeat.locate = { p }
        func spot(_ kept: CGPoint?) -> CGRect {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.titled, .resizable], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            if let kept { d.set(WindowSeat.Kept(corner: kept).raw, forKey: "two") } else { d.removeObject(forKey: "two") }
            let seat = WindowSeat(w, PanelRoom(), "two", d, on: WindowSeat.desk); defer { seat.end(); w.close() }
            return w.frame
        }
        let fresh = spot(nil), moved = spot(CGPoint(x: v.minX, y: v.maxY)); p = CGPoint(x: v.midX, y: v.midY); let back = spot(nil)
        check("포인터가 있는 모니터에 엶", far.contains(fresh) && abs(fresh.midX - far.midX) < 1 && fresh.midY > far.midY && moved.minX == far.minX && moved.maxY == far.maxY && v.contains(back) && abs(back.midX - v.midX) < 1, "\(fresh) \(moved) \(back)")
        // 진짜 편집 창: 다른 모니터의 오른쪽에 두었던 자리가 이 화면의 오른쪽으로 온다.
        let u = dir.appendingPathComponent("desk-\(getpid()).png"); defer { try? FileManager.default.removeItem(at: u) }
        try? Library.writePNG(page(600, 400), to: u, scale: 2); d.set(WindowSeat.Kept(corner: CGPoint(x: far.maxX - 200, y: far.maxY - 100)).raw, forKey: AnnotateWindow.seatKey)
        AnnotateWindow.open(u); let w = AnnotateWindow.front.first { $0.title == u.lastPathComponent }?.window
        check("편집 창도 지금 모니터에 엶", w.map { v.contains($0.frame) && abs($0.frame.maxX - v.maxX) < 1 } == true, "\(String(describing: w?.frame)) \(v)"); w?.close()
    }

    /// 사람이 바꾼 것만 담는지.
    private static func watch(_ d: UserDefaults, _ check: (String, Bool, String) -> Void) async {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.titled, .resizable], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0
        let room = PanelRoom(); room.window = w; room.wider = 200
        let seat = WindowSeat(w, room, "t", d, on: WindowSeat.desk); w.orderFrontRegardless(); defer { seat.end(); w.close() }
        let fresh = d.object(forKey: "t") == nil, first = w.frame
        room.fit(content: 520); await SelfTest.until(3000) { abs(w.frame.width - first.width - 200) < 1 && !room.moving }; await Moment.pass(200)
        let grew = w.frame != first, still = d.object(forKey: "t") == nil
        check("패널이 넓힌 것은 기억하지 않음", fresh && grew && still, "\(fresh) \(grew) \(still) \(w.frame)")
        w.setFrameOrigin(CGPoint(x: w.frame.minX + 30, y: w.frame.minY - 20)); let moved = WindowSeat.kept("t", d)
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: w); let sized = WindowSeat.kept("t", d), inside = w.contentView!.frame.size
        check("옮긴 자리와 바꾼 크기를 기억함", moved.size == nil && moved.corner == CGPoint(x: w.frame.minX, y: w.frame.maxY) && sized.size == CGSize(width: inside.width - 200, height: inside.height) && sized.corner == moved.corner, "\(moved) \(sized)")
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: w); w.setFrameOrigin(CGPoint(x: w.frame.minX + 5, y: w.frame.minY))
        let quiet = WindowSeat.kept("t", d) == sized; NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: w); w.setFrameOrigin(CGPoint(x: w.frame.minX + 5, y: w.frame.minY))
        check("전체 화면은 기억하지 않음", quiet && WindowSeat.kept("t", d) != sized, "")
        // 이미지 창처럼 한도로 기억하는 창
        var need = CGSize(width: 300, height: 300); let bound = WindowSeat(w, room, "n", d, on: WindowSeat.desk) { need }; defer { bound.end() }
        func drag(_ s: CGSize) -> CGSize? {
            NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: w); w.setContentSize(s)
            NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: w); return WindowSeat.kept("n", d).size
        }
        let easy = drag(CGSize(width: 820, height: 460)); need = CGSize(width: 2000, height: 2000); let tight = drag(CGSize(width: 780, height: 440))
        check("이미지보다 작게 둔 창만 한도로 기억함", easy == nil && tight == CGSize(width: 580, height: 440), "\(String(describing: easy)) \(String(describing: tight))")
    }

    /// 진짜 편집 창을 옮기고 닫았다가 다시 연다.
    private static func real(_ dir: URL, _ check: (String, Bool, String) -> Void, _ on: String) async {
        let u = dir.appendingPathComponent("seat-\(getpid()).png"), v = dir.appendingPathComponent("seat2-\(getpid()).png"); defer { try? FileManager.default.removeItem(at: u); try? FileManager.default.removeItem(at: v) }
        // 창은 포인터가 있는 모니터에 열린다. 점검하는 사람의 포인터가 어디 있든 첫 모니터에서 본다.
        let locate = WindowSeat.locate; WindowSeat.locate = { CGPoint(x: WindowSeat.areas[0].midX, y: WindowSeat.areas[0].midY) }; defer { WindowSeat.locate = locate }
        try? Library.writePNG(page(600, 400), to: u, scale: 2); try? Library.writePNG(page(600, 400), to: v, scale: 2)
        func window(_ u: URL) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == u.lastPathComponent } }
        guard AnnotateWindow.open(u), let w = window(u) else { check("편집 창 자리" + on, false, "못 엶"); return }
        let first = w.frame, area = WindowSeat.areas[0]; await Moment.pass(400)
        check("열린 뒤에 저절로 커지지 않음" + on, w.frame == first && first.width <= area.width, "\(first) \(w.frame) \(area)")
        w.setFrameOrigin(CGPoint(x: max(area.minX, min(first.minX - 40, area.maxX - w.frame.width)), y: area.minY + 50)); let put = w.frame; w.close(); await Moment.pass(100)
        AnnotateWindow.open(u); let again = window(u); let back = again?.frame
        AnnotateWindow.open(v); let next = window(v)?.frame
        check("다시 열면 그 자리" + on, back == put && put != first, "\(first) \(put) \(String(describing: back))")
        check("함께 열면 비켜 놓음" + on, next != nil && next?.origin != back?.origin && next?.size == back?.size, "\(String(describing: next))")
        let early = Desks.job(.print, in: again) != nil; await SelfTest.until(2000) { Desks.job(.print, in: again) != nil }
        check("인쇄는 이미지 창에서만" + on, Desks.job(.print, in: again) != nil && Desks.job(.print, in: nil) == nil && MenuAct.print.key == "p", "바로 \(early) 창 \(again != nil) 없음 \(Desks.job(.print, in: nil) == nil)")
        again?.close(); window(v)?.close()
    }

    /// 40점마다 글 한 줄이 있는 그림.
    private static func page(_ w: Int, _ h: Int) -> CGImage {
        let c = Renderer.bitmap(w, h)!; c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.7, alpha: 1))
        for y in stride(from: 10, to: h, by: 40) { for x in stride(from: 20, to: w - 30, by: 24) { c.fill(CGRect(x: x, y: h - y - 24, width: 14, height: 24)) } }
        return c.makeImage()!
    }
    private static func print(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let room = CGSize(width: 539, height: 786), long = page(1000, 9000), busy = PrintSheet.rows(long)
        let small = PrintSheet.plan(CGSize(width: 200, height: 100), room, []), wide = PrintSheet.plan(CGSize(width: 1078, height: 400), room, []), tall = PrintSheet.plan(CGSize(width: 539, height: 1000), room, []), many = PrintSheet.plan(CGSize(width: 1000, height: 9000), room, busy)
        check("작은 것은 키우지 않고 큰 것은 줄임", small.scale == 1 && wide.scale == 0.5 && abs(tall.scale - 0.786) < 0.001 && [small, wide, tall].allSatisfy { $0.cuts == [0...1] }, "\(small) \(wide) \(tall)")
        // 자른 곳이 글 줄 사이(40점마다 34~50 자리)인지
        let clean = many.cuts.dropLast().allSatisfy { let y = ($0.upperBound * 9000).truncatingRemainder(dividingBy: 40); return y <= 10.5 || y >= 33.5 }
        let joined = many.cuts.first?.lowerBound == 0 && many.cuts.last?.upperBound == 1 && zip(many.cuts, many.cuts.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound }, fits = many.cuts.allSatisfy { ($0.upperBound - $0.lowerBound) * 9000 * many.scale <= room.height + 0.01 }
        check("긴 이미지는 글 줄 사이에서 나눔", many.cuts.count >= 7 && clean && joined && fits, "\(many)")
        // 옅고 고른 그림도 가운데를 자르지 않는다. 100점마다 70점은 그림, 30점은 빈 곳.
        let g = Renderer.bitmap(400, 3000)!
        g.setFillColor(CGColor(gray: 1, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 400, height: 3000)); g.setFillColor(CGColor(srgbRed: 0.95, green: 0.84, blue: 0.93, alpha: 1))
        for y in stride(from: 0, to: 3000, by: 100) { g.fill(CGRect(x: 30, y: 3000 - y - 70, width: 340, height: 70)) }
        let soft = PrintSheet.plan(CGSize(width: 400, height: 3000), room, PrintSheet.rows(g.makeImage()!)).cuts.dropLast().map { ($0.upperBound * 3000).truncatingRemainder(dividingBy: 100) }
        check("옅은 그림도 가운데를 자르지 않음", !soft.isEmpty && soft.allSatisfy { $0 >= 69.5 || $0 < 0.5 }, "\(soft)")
        // 진짜 인쇄 일을 PDF로 받아 본다.
        func pdf(_ name: String, _ i: CGImage) -> PDFDocument? {
            let u = dir.appendingPathComponent("print-\(name).pdf"); try? FileManager.default.removeItem(at: u)
            let info = NSPrintInfo(); info.paperSize = CGSize(width: 595, height: 842); info.jobDisposition = .save; info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = u
            let op = PrintSheet.operation(i, scale: 2, title: name, info: info); op.showsPrintPanel = false; op.showsProgressPanel = false
            return op.run() ? PDFDocument(url: u) : nil
        }
        let one = pdf("one", page(600, 400)), land = pdf("wide", page(2400, 1200)), paged = pdf("long", page(1600, 9000))
        func size(_ p: PDFDocument?) -> CGSize { p?.page(at: 0)?.bounds(for: .mediaBox).size ?? .zero }
        for (n, p) in [("one", one), ("wide", land), ("long", paged)] { for i in 0..<min(3, p?.pageCount ?? 0) {
            if let q = p?.page(at: i) { let t = q.thumbnail(of: CGSize(width: 420, height: 594), for: .mediaBox); if let c = t.cgImage(forProposedRect: nil, context: nil, hints: nil) { try? Library.writePNG(c, to: dir.appendingPathComponent("print-\(n)-\(i).png"), scale: 1) } }
        } }
        check("인쇄한 장수와 종이 방향", one?.pageCount == 1 && land?.pageCount == 1 && (paged?.pageCount ?? 0) >= 3 && size(one).width < size(one).height && size(land).width > size(land).height, "\(one?.pageCount ?? 0) \(size(one)) \(size(land)) \(paged?.pageCount ?? 0)")
    }
}
