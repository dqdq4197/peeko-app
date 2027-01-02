@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 시간 눈금: 간격, 자리, 누르고 끌기, 가리킨 때, 끄는 칸의 때, 장면 미리 보기.
@MainActor
enum RuleTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        Listen.silent = true; defer { Listen.silent = false }
        // 어떤 길이든 숫자가 겹치지 않고, 너무 성기지도 않다.
        var bad: [String] = []
        for per in stride(from: -7.0, through: 3.8, by: 0.05).map({ exp($0) }) {
            let s = Ticks.step(per), w = CGFloat(s.big / per)
            if w < Ticks.room || per > 0.0014 && s.big < 3600 && w > Ticks.room * 2.6 { bad.append("\(per) \(w)") }
        }
        check("숫자가 겹치지도 성기지도 않음", bad.isEmpty, bad.prefix(4).joined(separator: ", "))
        check("눈금 숫자는 쓰는 만큼만", Ticks.name(5, 5) == "0:05" && Ticks.name(5.5, 0.5) == "0:05.5" && Ticks.name(600, 600) == "10:00", "")
        do { try await window(dir, check) } catch { check("시간 눈금 창", false, "\(error)") }
    }
    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "rule.mov"); MovieNote.setClicks([ClickSpot(t: 2.5, x: 0.3, y: 0.4), ClickSpot(t: 7, x: 0.7, y: 0.6)], url)
        guard let m = await MovieModel.load(url) else { check("눈금 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        m.roomy = true; m.setZoom(true); m.edit { m.zooms = [Zoom(start: 4, end: 6, scale: 1.7, stops: [.init(t: 4, x: 0.5, y: 0.5)])] }
        m.addEffect(Sfx.of("tone-props-doorbell")!, at: 8); m.picked = nil; m.pickedEffect = nil; m.side = nil; await nap(500)
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let pad = find(host, Aim.Pad.self) else { check("마우스를 받는 자리", false, ""); return }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("rule-\(n).png")) }
        let all = m.stripWidth, r = m.ruler(all)
        /// 시간 줄의 왼쪽 위에서 잰 자리를 창의 자리로.
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { pad.convert(CGPoint(x: x, y: y), to: nil) }
        func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: at(x, y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        let film: CGFloat = 24, rule = TimeRule.film + 8 - TimeRule.tuck + TimeRule.height / 2, zoom = TimeRule.film + 8 + TimeRule.room + 13, effect = zoom + LaneShelf.full
        check("자리를 필름과 줄에 맞게 받음", abs(pad.bounds.width - all) < 0.5 && abs(pad.bounds.height - (effect + 13)) < 1.5, "\(pad.bounds) \(effect)")

        // 가만히 있을 때: 눈금만
        snap("rest"); check("가만히 있으면 눈금만", TimeRule.label(m, r) == nil && m.pointed(all) == nil && !m.peeking, "")
        // 눈금을 누르면 그때로. 새 줌은 생기지 않는다.
        m.seek(1); await nap(60)
        mouse(.leftMouseDown, r.x(5), rule); await nap(40); mouse(.leftMouseUp, r.x(5), rule); await nap(60)
        check("눈금을 누르면 그때로", abs(m.time - 5) < 0.05 && m.zooms.count == 1 && m.picked == nil, "\(m.time) \(m.zooms.count)")
        mouse(.leftMouseDown, r.x(5), rule); mouse(.leftMouseDragged, r.x(7) + 2, rule); await nap(40)
        let near = m.time; mouse(.leftMouseDragged, r.x(9), rule); await nap(40); let far = m.time; mouse(.leftMouseDragged, all + 60, rule); await nap(40); let past = m.time; mouse(.leftMouseUp, all + 60, rule); await nap(60)
        check("끌면 따라오고 클릭한 때에 붙음", abs(near - 7) < 1e-6 && abs(far - 9) < 0.05 && past <= m.trim.end && past > 9.8, "\(near) \(far) \(past)")
        check("놓으면 흐르기를 멈춤", !m.tow.held && m.grasp == nil, "")

        // 줄 위에서 가리키면 때만, 필름 위에서는 장면까지
        pad.tell(at(r.x(3), zoom)); await nap(400)
        let l = TimeRule.label(m, r); check("줄 위에서는 때가 눈금에", l?.text == "0:03.0" && abs((l?.x ?? 0) + 27 - r.x(3)) < 0.6 && !m.peeking, "\(String(describing: l))"); snap("lane")
        pad.tell(at(r.x(3), film)); check("지나가기만 하면 장면이 나오지 않음", !m.peeking, "")
        for _ in 0..<SelfTest.patient(40) where m.peek == nil || !m.peeking { await nap(50) }
        check("필름에 머물면 그때의 장면", m.peeking && abs((m.peek?.at ?? 0) - 3) < 0.05 && TimeRule.label(m, r) == nil && m.time > 9, "\(m.peeking) \(m.peek?.at ?? -1)"); snap("film")
        for t in stride(from: 3.0, through: 8.0, by: 0.25) { pad.tell(at(r.x(t), film)) }
        for _ in 0..<SelfTest.patient(40) where abs((m.peek?.at ?? 0) - 8) > 0.05 { await nap(50) }
        check("훑으면 마지막 자리의 장면", abs((m.peek?.at ?? 0) - 8) < 0.05, "\(m.peek?.at ?? -1)")
        if let i = m.peek?.image, let want = await still(url, 8) { check("미리 보기가 진짜 그 장면", zip(EditorTest.pixel(i, i.width / 2, i.height / 2), EditorTest.pixel(want, want.width / 2, want.height / 2)).allSatisfy { abs(Int($0) - Int($1)) < 14 }, "") } else { check("미리 보기가 진짜 그 장면", false, "") }
        m.togglePlay(); await nap(120); check("재생하는 동안에는 없음", m.pointed(all) == nil, ""); m.stopPlaying(); await nap(60)
        pad.mouseExited(with: NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        check("벗어나면 사라짐", m.point == nil && !m.peeking, "")

        // 칸을 고르면 띠만, 끌면 처음과 끝과 길이
        m.seek(1); m.pick(m.zooms[0].id); m.side = nil; await nap(400)
        check("고르기만 하면 알약이 없음", m.pickedReach.map { $0.lane == .zoom && abs($0.a - 4) < 1e-6 && abs($0.b - 6) < 1e-6 } == true && TimeRule.label(m, r) == nil, ""); snap("picked")
        mouse(.leftMouseDown, r.x(5), zoom); mouse(.leftMouseDragged, r.x(5) + 10, zoom); mouse(.leftMouseDragged, r.x(5) + CGFloat(1.3 / r.per), zoom); await nap(80)
        let a = m.pickedReach?.a ?? 0, t = TimeRule.label(m, r)?.text
        check("끌면 처음, 끝, 길이", m.grasp?.lane == .zoom && t == "\(MovieModel.clock(a, fine: true)) – \(MovieModel.clock(a + 2, fine: true)) · 2.0초" && abs(a - 5.3) < 0.2, "\(t ?? "없음") \(a)")
        mouse(.leftMouseDragged, r.x(5) + CGFloat(3 / r.per) + 2, zoom); await nap(80); snap("drag")
        check("클릭한 때에 맞으면 선이 섬", m.grasp?.mark.map { abs($0 - 7) < 1e-6 } == true && abs((m.pickedReach?.a ?? 0) - 7) < 1e-6, "\(String(describing: m.grasp))")
        mouse(.leftMouseUp, r.x(5) + CGFloat(3 / r.per) + 2, zoom); await nap(80); check("놓으면 다시 띠만", m.grasp == nil && TimeRule.label(m, r)?.tint == nil, "")
        m.picked = nil; m.side = nil; await nap(500)
        mouse(.leftMouseDown, r.x(8) + 4, effect); mouse(.leftMouseDragged, r.x(8) + 20, effect); mouse(.leftMouseDragged, r.x(8) + 4 + CGFloat(1 / r.per), effect); await nap(80)
        check("효과음은 시작하는 때만", m.grasp?.lane == .effect && TimeRule.label(m, r)?.text == "0:09.0", "\(TimeRule.label(m, r)?.text ?? "없음")"); mouse(.leftMouseUp, r.x(9), effect); await nap(60)

        // 앞을 자르면 눈금도 저장될 영상의 처음부터 잰다
        m.setStart(2); m.aim(nil); await nap(80); let c = m.ruler(all); pad.tell(at(c.x(5), zoom)); await nap(40)
        check("앞을 자르면 남긴 곳부터 잼", TimeRule.label(m, c)?.text == "0:03.0", "\(TimeRule.label(m, c)?.text ?? "없음")")
        pad.tell(at(c.x(1), zoom)); check("잘라 낸 곳에서는 없음", m.pointed(all) == nil, "")
        // 늘리면 촘촘해지고 보이는 만큼만 그린다
        m.stretch(to: 8, at: c.x(5), all); let z = m.ruler(all), s = Ticks.step(z.per), n = Ticks.seen(z, 2, 10, s.big)?.count ?? 0
        check("늘리면 촘촘하게, 보이는 만큼만", s.big < Ticks.step(c.per).big && n > 3 && n < 14, "\(s.big) \(n)"); await nap(500); snap("stretch")
    }
    private static func still(_ url: URL, _ t: Double) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
}
