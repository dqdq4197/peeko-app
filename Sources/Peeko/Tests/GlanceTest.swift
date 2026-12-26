@testable import PeekoCore
import AppKit
import SwiftUI

/// 동영상에서 누르기 전에 미리 보기: 머물 때만 나오고, 영상의 크기와 재생 위치, 편집한 것은 그대로인지.
@MainActor
enum GlanceTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 박자. 스치거나 바로 누르면 아무것도 나오지 않는다.
        // 느린 컴퓨터에서는 쉬는 시간이 늘어나 스친 것이 머문 것이 되기도 하므로 몇 번 더 본다.
        var seen: [Int?] = [], passed = false, pressed = false, slid = false
        for _ in 0..<SelfTest.patient(1) where !(passed && pressed && slid && seen == [1, 2, nil]) {
        seen = []; let g = Glance<Int> { seen.append($0) }
        g.over(1); await nap(200); g.over(nil); await nap(400); passed = seen.isEmpty
        g.over(1); await nap(200); g.end(); await nap(400); pressed = seen.isEmpty
        g.over(1); await nap(650); g.over(nil); await nap(20); g.over(2); await nap(200); slid = seen == [1, 2]
        g.over(nil); await nap(250)
        }
        check("머물 때만 비추고, 옆 칸으로는 바로 이어짐", passed && pressed && slid && seen == [1, 2, nil], "\(passed) \(pressed) \(seen)")
        let old = MovieModel.defaults; MovieModel.defaults = nil; Listen.silent = true; defer { MovieModel.defaults = old; Listen.silent = false }
        do { try await window(dir, check) } catch { check("동영상 미리 보기", false, "\(error)") }
    }
    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let given = ProcessInfo.processInfo.environment["PEEKO_FILM"].map { URL(fileURLWithPath: $0) }, url: URL
        if let given { url = dir.appendingPathComponent("glance.mov"); try? FileManager.default.removeItem(at: url); try FileManager.default.copyItem(at: given, to: url) } else { url = try await MusicTest.film(dir, "glance.mov") }
        guard let m = await MovieModel.load(url) else { check("미리 보기 창", false, ""); return }
        let size = CGSize(width: 1240, height: 820)
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.setContentSize(size); w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let s = find(host, MovieStage.Screen.self), let c = find(host, CaptionStage.self) else { check("영상 자리", false, ""); return }
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { s.tick(); await nap(16) } }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("glance-\(n).png")) }
        let said: [(Double, [String])] = [(0.4, ["먼저", "이번", "주", "매출부터", "볼게요"]), (3.2, ["새로", "들어온", "주문을", "누르면"]), (7, ["손님이", "남긴", "말이", "보입니다"])]
        // 넘겨받은 영상에 남은 편집이 있어도 같은 데서 시작한다.
        m.captionLook = CaptionLook(); m.stage = Stage(); m.zooms = []; m.notes = []
        m.edit { m.captions = said.map { l in Caption(file: nil, words: l.1.enumerated().map { Caption.Word($1, l.0 + Double($0) * 0.4, l.0 + Double($0) * 0.4 + 0.38) }) } }
        m.captionTab = true; m.open(.note); m.dropPick(); m.seek(3.7); await run(600)

        // 자막 모양
        let work = m.captionLook, n = m.done.count, time = m.time, line = c.spot?.line
        // GitHub의 Mac은 '동작 줄이기'가 켜져 있다. 어디서 돌려도 흐르는 것과 멈춘 것을 모두 본다.
        let own = Motion.forced; Motion.forced = true; defer { Motion.forced = own }
        m.glance(CaptionLook.Style.spot); var calm: Set<Double> = []
        for _ in 0..<60 { s.tick(); if c.trial != nil { calm.insert(c.acting) }; await nap(16) }
        check("동작 줄이기를 켰으면 모양만 바뀌고 흐르지 않음", c.trial?.style == .spot && calm == [time] && c.spot?.line == line, "\(calm)")
        m.glance(CaptionLook.Style?.none); await run(300); Motion.forced = false
        let began = Moment.now; CaptionStage.onFirst = { Moment.stall(0.4) }; defer { CaptionStage.onFirst = nil }; m.glance(CaptionLook.Style.spot)
        // 다 지나갈 때까지 지켜본다. 언제 처음 보고 몇 번 보는지는 컴퓨터의 빠르기에 달렸으므로, 볼 때마다 시계에 맞는 때를 보이는지 잰다.
        // 낱말이 옮겨 가는 것은 줄 전체를 촘촘히 훑어 본다. PEEKO_GAP은 느린 컴퓨터를 흉내 낼 때 보는 틈(ms)을 늘린다.
        let from = m.nearestCaption(time)!.start + 0.001, to = said[1].0 + 1.4, gap = ProcessInfo.processInfo.environment["PEEKO_GAP"].flatMap { Int($0) } ?? 16
        var off = 0.0, timed = 0
        var acts: [Double] = [], longest = 0.0, before = Moment.now
        while Moment.now - began < 20, c.trial.map({ Moment.now - $0.since < 2.7 }) ?? true {
            let was = c.trial, a = Moment.now; s.tick(); let b = Moment.now
            if let t = c.trial {
                acts.append(c.acting)
                // 이번에 처음 나온 그림은 첫 낱말이고, 그 뒤로는 재기 전과 잰 뒤의 시계 사이에 든다.
                let low = was?.shown == true ? CaptionStage.said(from, to, a - t.since) : from, high = was?.shown == true ? CaptionStage.said(from, to, b - t.since) : from
                off = max(off, low - c.acting, c.acting - high); timed += 1
            }
            await nap(gap); let now = Moment.now; longest = max(longest, now - before); before = now
        }
        let early = (c.trial?.since ?? 0) - began > 0.38; snap("spot")
        var lit: [CGRect] = []
        if let t = c.trial, let f = m.triedFilm(t.style, c.bounds.size, scale: w.backingScaleFactor), let b = acts.last {
            for u in stride(from: from, through: b, by: 0.01) { if let k = f.mark(u)?.state.chip, lit.last != k { lit.append(k) } }
        }
        let fresh = from > said[1].0 - 0.1 && from < said[1].0 + 0.01 && c.trial.map { $0.shown && abs($0.since - $0.asked - 0.4) < 0.001 } == true && timed > 2 && off < 0.002 && abs((acts.last ?? 0) - to) < 0.002, flows = zip(acts, acts.dropFirst()).allSatisfy { $1 >= $0 }
        check("자막 모양을 비추면 낱말이 말하듯 지나감", early && fresh && flows && Set(lit.map { Int($0.midX) }).count > 6 && zip(lit, lit.dropFirst()).allSatisfy { $1.midX >= $0.midX - 0.5 },
              "칸이 옮겨 간 자리 \(Set(lit.map { Int($0.midX) }).count), 본 횟수 \(acts.count), 가장 긴 틈 \(Int(longest * 1000))ms, \(early) \(fresh) \(flows), 시계와 어긋남 \(off), 첫 그림 \(Int((c.trial.map { $0.since - $0.asked } ?? 0) * 1000))ms, \(acts.first ?? -1)~\(acts.last ?? -1)")
        let last = c.acting; await run(400)
        check("한 번 지나간 뒤 멈춤", c.acting == last && c.trial != nil, "\(last)")
        check("재생 위치와 고친 것은 그대로", m.time == time && !m.playing && m.captionLook == work && m.done.count == n && m.noteFilm(card: m.size, space: ZoomPainter.film) != nil && c.spot?.line == line, "")
        m.glance(CaptionLook.Style?.none); await run(300)
        check("떼면 원래 모양", c.trial == nil && c.spot?.line == line, "")
        m.seek(6.2); await run(400); let bare = c.spot == nil
        m.glance(CaptionLook.Style.flow); await run(800); let lent = c.trial?.line.id == m.shownCaptions[2].id && c.spot != nil; snap("lent")
        m.glance(CaptionLook.Style?.none); await run(300)
        check("자막이 없는 곳에서는 가까운 줄을 잠깐 빌려 옴", bare && lent && c.spot == nil && m.time == 6.2, "\(bare) \(lent)")

        // 배경
        let room = s.room
        var frame = m.stage; frame.backdrop = 1
        m.glance(frame); await run(700); let none = m.glances.value == nil && s.room == room
        check("배경이 없을 때는 영상이 움직이지 않음", none, "")
        m.changeStage { $0.backdrop = 0 }; m.open(.backdrop); await run(900)
        let kept = m.stage, spot = s.room, edits = m.done.count
        var wide = kept; wide.backdrop = 1; wide.padding = 0.2; m.glance(wide); await run(600); let same = m.glances.value == nil
        var other = kept; other.backdrop = 1; m.glance(other); await run(900); let on = m.worn.backdrop == 1 && s.room == spot; snap("back")
        check("배경은 색만 비추고 크기는 그대로", same && on && m.stage == kept && m.dressed == kept && m.done.count == edits && m.plate() != nil, "\(same) \(on)")
        m.togglePlay(); await run(300); let quiet = m.playing && m.glances.value == nil; m.glance(other); await run(600)
        check("재생하면 거두고, 재생 중에는 나오지 않음", quiet && m.glances.value == nil && m.worn == m.dressed, "\(quiet)")
        m.stopPlaying(); await run(400)
        m.glance(other); await run(600); m.changeStage { $0.backdrop = 1 }; let set = m.glances.value == nil && m.stage.backdrop == 1 && m.done.count == edits + 1
        m.undo(); await run(300); check("누르면 정해지고 한 번에 취소", set && m.stage.backdrop == 0, "")
        m.glance(other); await run(600); m.open(nil); check("패널을 닫으면 거둠", m.glances.value == nil, "")

        // 실제 칸에 마우스 이벤트를 보낸다. 사용자의 포인터는 움직이지 않는다.
        func over(_ x: CGFloat, _ y: CGFloat) { host.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
        /// 패널을 위에서 아래로 훑어 처음 비춰 보려는 칸을 찾는다.
        func reach(_ x: CGFloat) async -> MovieModel.Trial? {
            for y in stride(from: CGFloat(60), to: size.height - 20, by: 14) { over(x, y); await nap(60); if m.glances.asked != nil { await run(650); return m.glances.value } }
            return nil
        }
        // 화면 밖의 창에는 올린 것이 전해지지 않아 잠깐 화면 안에 둔다.
        w.setFrameOrigin(CGPoint(x: 60, y: 60)); await nap(200)
        let left = size.width - SideRail.width - PanelSize.width
        m.seek(3.7); m.open(.note); await run(600); let a = await reach(left + PanelSize.width / 2); snap("hover"); over(300, 300); await run(250); let gone = m.glances.value == nil
        m.open(.backdrop); await run(600); let b = await reach(left + PanelSize.inset + 17 + 40 * 2); over(300, 300); await run(250)
        var hue = false; if case .stage(let t) = b { hue = t.backdrop != 0 && t.padding == kept.padding }
        if !(await SelfTest.hovers()) { check("칸에 마우스를 올려 두면 나옴 (마우스를 전하지 않는 환경이라 건너뜀)", true, "") } else { check("칸에 마우스를 올려 두면 나옴", a == .caption(.flow) && gone && hue && m.glances.value == nil, "\(String(describing: a)) \(gone) \(hue)") }
    }
}
