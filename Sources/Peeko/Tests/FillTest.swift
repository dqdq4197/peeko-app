@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 다른 비율의 틀을 영상으로 채우기.
@MainActor
enum FillTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func image(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("fill-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults }
        sums(check)
        let url = dir.appendingPathComponent("fill.mov")
        do { try await DemoFilm.make(url); try await work(url, dir, check) } catch { check("채우기", false, "\(error)") }
    }

    private static func sums(_ check: (String, Bool, String) -> Void) {
        let c = DemoFilm.clicks, base = CGSize(width: 0.3515625, height: 1), all = CGSize(width: 1, height: 1)
        let p = Pan(base: base, path: Pan.path(c, PanWork(), base: base, duration: 14))
        check("누를 때마다 그곳이 보임", c.allSatisfy { let v = p.view($0.t); return $0.x > v.minX + 0.02 && $0.x < v.maxX - 0.02 }, "\(c.map { p.view($0.t).minX })")
        check("사이에는 가만히", p.view(2.5) == p.view(3.9) && p.view(0) == p.view(1.9), "")
        var most = 0.0, far = 0.0; for i in 1..<Int(14 * 60) { let a = p.view(Double(i - 1) / 60), b = p.view(Double(i) / 60); most = max(most, abs(a.minX - b.minX)); far = max(far, b.maxX) }
        check("뚝뚝 끊기지 않고 밖으로 나가지 않음", most < 0.04 && far <= 1 + 1e-9, "\(most) \(far)")
        let near = Pan.path([ClickSpot(t: 1, x: 0.5, y: 0.5), ClickSpot(t: 3, x: 0.56, y: 0.1)], PanWork(), base: base, duration: 5)
        check("이미 보이는 곳을 누르면 그대로", near.stops.count == 1, "\(near.stops.count)")
        var hand = PanWork(); hand.hands = [.init(t: 3, x: 0.2, y: 0.5)]
        let q = Pan(base: base, path: Pan.path(c, hand, base: base, duration: 14))
        check("끌어 놓은 곳은 다음 클릭까지", abs(q.view(3.5).midX - 0.2) < 0.001 && abs(q.view(5).midX - c[1].x) < 0.001 && q.view(1) == p.view(1), "\(q.view(3.5).midX) \(q.view(5).midX)")
        var off = PanWork(); off.follow = false; off.spot = .init(t: 0, x: 0.7, y: 0.5)
        check("따라가기를 끄면 한곳에", Set([0.0, 5, 13].map { Pan(base: base, path: Pan.path(c, off, base: base, duration: 14)).view($0).midX }).count == 1, "")
        // 줌: 바탕이 전부이면 예전과 같고, 좁으면 그 안에서 다가간다
        let z = Zoom(start: 1, end: 6, scale: 2, stops: [.init(t: 1, x: 0.3, y: 0.4), .init(t: 3.5, x: 0.9, y: 0.7)]); var gap = 0.0
        for i in 0..<360 { let t = Double(i) / 60, a = z.view(t), b = z.view(t, from: CGRect(x: 0, y: 0, width: 1, height: 1 - 1e-12)); gap = max(gap, abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width)) }
        check("채우지 않으면 줌은 예전과 같음", gap < 1e-9, "\(gap)")
        let zooms = [z]; var jump = 0.0, odd = 0.0
        for i in 1..<840 { let a = zooms.view(Double(i - 1) / 60, p), b = zooms.view(Double(i) / 60, p); jump = max(jump, abs(a.midX - b.midX), abs(a.width - b.width)); odd = max(odd, abs(b.width / b.height - base.width), b.maxX - 1, -b.minX, b.maxY - 1, -b.minY) }
        check("줌이 틀 안에서 매끄럽게 이어짐", jump < 0.05 && odd < 1e-9 && abs(zooms.view(3, p).width - base.width / 2) < 1e-9, "\(jump) \(odd)")
        let taps = [ClickSpot(t: 2, x: 0.3, y: 0.5), ClickSpot(t: 3.5, x: 0.44, y: 0.5)], auto = Zoom.auto(taps, duration: 8)[0], wide = auto.widened(taps, base), v = wide.view(3.5, from: p.view(3.5))
        check("좁은 틀에서는 줌도 누른 곳마다 들름", auto.stops.count == 1 && wide.stops.count == 2 && v.contains(CGPoint(x: 0.44, y: 0.5)) && auto.widened(taps, all) == auto && wide.widened(taps, base) == wide, "\(wide.stops.count) \(v)")
        let rests = Pan.rests([(0, 0.1, 0.1), (0.3, 0.2, 0.2), (0.5, 0.6, 0.5), (0.52, 0.605, 0.5), (3, 0.9, 0.9)], duration: 3.5)
        check("누르지 않았으면 머문 곳을", rests.count == 1 && rests[0].x == 0.6 && rests[0].t == 0.5, "\(rests)")
        let bad = PanWork(follow: true, spot: .init(t: 0, x: .nan, y: 0), hands: [.init(t: 99, x: 0.5, y: 0.5), .init(t: 3, x: 0.5, y: 0.5)]).checked(10)
        check("깨진 값은 버림", bad.spot == nil && bad.hands.count == 1, "")
        // 예전에 저장한 배경 설정
        let old = try? JSONDecoder().decode(Stage.self, from: Data(#"{"solidColor":[0.9,0.92,0.95,1],"blur":0,"padding":0.07,"corner":0.02,"shadow":0.45,"inset":0,"balance":false,"align":4,"ratio":0.5625,"backdrop":5}"#.utf8))
        check("예전에 고른 비율은 맞추기 그대로", old != nil && old?.fills == nil && old?.ratio == 0.5625, "")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-fill-\(getpid())"); try? Data("fill \(getpid())".utf8).write(to: file); defer { try? FileManager.default.removeItem(at: file) }
        MovieNote.setWork(.init(stage: Stage(ratio: 1)), file); let bare = MovieNote.work(file, duration: 5)?.stage; MovieNote.setWork(.init(stage: Stage(ratio: 1, fills: false)), file)
        check("예전에 배경 없이 남아 있던 비율은 쓰지 않음", bare?.ratio == nil && MovieNote.work(file, duration: 5)?.stage?.ratio == 1, "")
    }

    private static func work(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url), m.raw != nil else { check("채울 영상 열기", false, ""); return }
        let clean = m.done.count
        m.changeStage { $0.ratio = 9.0 / 16; $0.fills = true }
        let f = m.frame(.original), card = m.plate()!.card
        check("배경 없이 9:16으로 채움", abs(f.width / f.height - 9.0 / 16) < 0.002 && f.height == 1200 && card.size == f && m.changed, "\(f) \(card)")
        let out = dir.appendingPathComponent("fill-out.mov")
        func export(_ trim: Trim) async throws { try await MovieExport.run(url, to: out, trim: trim, quality: .original, muted: true, zooms: m.joinedZooms, pan: m.pan, plan: m.reel.plan, plate: m.plate(), pointer: m.pointerFilm) }
        try await export(m.trim)
        // 원본에서 같은 곳을 잘라 견준다
        var worst = 0.0
        for t in [1.0, 5.5, 8.6, 12.5] {
            let made = try await image(out, t), src = try await image(url, t), v = m.view(t), cut = src.cropping(to: CGRect(x: v.minX * 1920, y: 0, width: v.width * 1920, height: 1200))!
            try? Library.writePNG(made, to: dir.appendingPathComponent("fill-\(t).png"), scale: 1)
            // 포인터가 없는 곳만 본다.
            var d = 0.0, n = 0.0
            for x in stride(from: 20, to: made.width - 20, by: 37) { for y in stride(from: 20, to: 1180, by: 53) {
                let c = m.show?.scene(t).map { CGPoint(x: ($0.at.x / 960 - v.minX) / v.width * 675, y: $0.at.y * 2) } ?? .zero
                if hypot(Double(x) - c.x, Double(y) - c.y) < 160 { continue }
                let a = EditorTest.pixel(made, x, y), b = EditorTest.pixel(cut, x, y); d += Double(abs(Int(a[0]) - Int(b[0]))); n += 1
            } }
            worst = max(worst, d / n)
        }
        check("저장한 영상이 정한 곳을 원래 화소로 담음", worst < 5, String(format: "%.2f", worst))
        let gif = dir.appendingPathComponent("fill.gif"), short = { var t = Trim(duration: 14); t.setStart(5); t.setEnd(5.5); return t }()
        try await GIF.convert(url, to: gif, trim: short, pan: m.pan, plate: m.gifPlate(), pointer: m.pointerFilm)
        let g = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 2, nil)!; check("GIF도 같은 비율", abs(Double(g.width) / Double(g.height) - 9.0 / 16) < 0.004, "\(g.width)×\(g.height)")
        // 배경과 함께
        m.changeStage { $0.backdrop = 5; $0.padding = 0.07 }
        let l = m.layout; check("배경과 여백을 더해도 틀은 9:16", abs(l.out.width / l.out.height - 9.0 / 16) < 0.004 && l.card.height == 1200 && l.card.width < 675 && l.radii.allSatisfy { $0 > 0 }, "\(l.out.size) \(l.card.size)")
        try await export(short); try? Library.writePNG(try await image(out, 0.2), to: dir.appendingPathComponent("fill-backdrop.png"), scale: 1)
        m.changeStage { $0.padding = 0.3 }; check("여백을 끝까지 넓혀도 됨", m.layout.card.width > 100 && abs(m.layout.out.width / m.layout.out.height - 9.0 / 16) < 0.01, "\(m.layout.card.size)")
        // 자르지 않고 맞추면 검은 띠
        m.changeStage { $0 = Stage(); $0.ratio = 1 }
        try await export(short); let bar = try await image(out, 0.2); check("배경 없이 맞추면 위아래가 검게", bar.width == bar.height && EditorTest.pixel(bar, 900, 20)[0] < 6 && EditorTest.pixel(bar, 900, 1000)[0] > 100, "\(bar.width)×\(bar.height)")
        m.changeStage { $0 = Stage() }; check("자동으로 돌아오면 원래대로", m.plate() == nil && m.pan == nil && m.view(5) == .unit, ""); while m.done.count > clean { m.undo() }
        m.close(); try await window(url, dir, check)
    }

    private static func window(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("채우기 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close() }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("fill-\(n).png")) }
        func screen(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { screen($0) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        m.open(.backdrop); await nap(700); snap("before")
        guard let s = screen(host) else { check("영상 자리", false, ""); return }
        // 화면 밖의 창에는 주사율 신호가 오지 않아 직접 돌린다.
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { s.tick(); await nap(16) } }
        m.changeStage { $0.ratio = 9.0 / 16; $0.fills = true }; m.seek(5.5)
        var bent = 0.0; for _ in 0..<40 { await run(16); let v = s.seen, r = s.room; bent = max(bent, abs((r.width / v.width) / (r.height / v.height) / 1.6 - 1)) }
        check("틀이 바뀌는 동안에도 찌그러지지 않음", bent < 0.012, "\(bent)")
        for _ in 0..<SelfTest.patient(80) where s.ghosted < 0.2 { await run(50) }
        await run(400); check("잘리는 곳이 흐리게 비침", s.ghosted > 0.2 && abs(s.room.width / s.room.height - 9.0 / 16) < 0.005 && abs(s.seen.midX - m.view(5.5).midX) < 0.002, "\(s.ghosted) \(s.room)"); snap("open")
        // 끌어서 옮기기
        let r = s.convert(s.room, to: nil), at = CGPoint(x: r.midX, y: r.midY), x0 = m.view(5.5).midX, n = m.done.count
        let on = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        s.mouseMoved(with: on); let open = NSCursor.current == .openHand; s.mouseExited(with: on)
        check("끌 수 있음, 커서는 손 모양", m.canPan && s.aiming && open && NSCursor.current == .arrow, "\(open)")
        mouse(.leftMouseDown, at); for i in 1...8 { mouse(.leftMouseDragged, CGPoint(x: at.x + CGFloat(i) * r.width / 16, y: at.y)); await run(16) }; mouse(.leftMouseUp, CGPoint(x: at.x + r.width / 2, y: at.y)); await run(200)
        let moved = m.view(5.5).midX
        check("오른쪽으로 끌면 왼쪽이 보임", x0 - moved > 0.13 && x0 - moved < 0.19 && m.done.count == n + 1 && m.panWork.hands.count == 1 && m.slid && !m.playing, "\(x0) → \(moved), \(m.panWork.hands)")
        check("다음 클릭부터는 다시 따라감", abs(m.view(8.2).midX - DemoFilm.clicks[2].x) < 0.02, "\(m.view(8.2).midX)"); snap("dragged")
        let kept = MovieNote.work(url, duration: 14)?.pan; check("파일에 남음", kept == m.panWork, "")
        m.undo(); await run(100); check("한 번에 취소", m.panWork == PanWork() && abs(m.view(5.5).midX - x0) < 1e-6, "")
        m.setFollow(false); let hold = m.view(1); check("따라가기를 끄면 보던 곳에", abs(hold.midX - x0) < 1e-6 && m.view(12) == hold, "\(hold.midX)"); m.undo()
        // 줌과 함께
        m.setZoom(true); m.seek(5.1); await run(500); let v = m.view(5.1); check("줌을 켜면 누른 곳으로 더 다가감", v.width < 0.2 && v.contains(CGPoint(x: DemoFilm.clicks[1].x, y: DemoFilm.clicks[1].y)) && !m.canPan, "\(v)"); await run(500); snap("zoom")
        m.pick(m.zooms[0].id); m.open(.zoom); await run(700); snap("aim"); let half = 0.5 * m.slot.width / m.zooms[0].scale; m.edit { m.aim(to: CGPoint(x: 0, y: 0.5)) }; check("줌 자리도 틀 안에서 맞춤", m.zooms[0].stops.contains { abs($0.x - half) < 1e-6 }, "\(half) \(m.zooms[0].stops.map(\.x))"); m.undo(); m.setZoom(false); m.dropPick()
        // 조각을 지워도 따라감
        m.reel = Reel(duration: 14, clips: [Clip(start: 0, end: 4), Clip(start: 7, end: 14)]); check("지운 곳의 클릭은 따라가지 않음", abs(m.view(5.1).midX - DemoFilm.clicks[2].x) < 0.02 && m.pan!.path.stops.count == 3, "\(m.view(5.1).midX) \(m.pan!.path.stops.count)"); m.reel = Reel(duration: 14, clips: nil)
        // 재생하면 걷힌다
        m.open(.backdrop); m.seek(4); await run(300); m.togglePlay(); await SelfTest.until(700, tick: s.tick) { s.ghosted == 0 }; check("재생하면 양옆이 사라짐", s.ghosted == 0 && m.playing, "\(s.ghosted)"); m.stopPlaying(); await run(700)
        w.appearance = NSAppearance(named: .aqua); m.changeStage { $0.backdrop = 5 }; m.seek(8.5); await run(900); snap("light")
        m.changeStage { $0.fills = nil }; await run(700); snap("fit"); m.close()
    }
}
