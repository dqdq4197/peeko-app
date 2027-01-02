@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 얇은 시간 줄: 다루는 줄만 펼치기, 올리면 커지기, 누르면 바뀌기, 높이가 그대로인지.
@MainActor
enum LaneShelfTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("shelf-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false }
        do { try await window(dir, check) } catch { check("얇은 시간 줄", false, "\(error)") }
    }
    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        // 진짜 화면으로 볼 때는 녹화한 영상을 넘겨준다.
        let given = ProcessInfo.processInfo.environment["PEEKO_FILM"].map { URL(fileURLWithPath: $0) }, url: URL
        if let given { url = dir.appendingPathComponent("shelf.mov"); try? FileManager.default.removeItem(at: url); try FileManager.default.copyItem(at: given, to: url) } else { url = try await MusicTest.film(dir, "shelf.mov") }
        guard let m = await MovieModel.load(url) else { check("얇은 줄 창", false, ""); return }
        let size = CGSize(width: 1000, height: 720)
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("shelf-\(n).png")) }
        check("처음에는 줄을 모두 펼쳐 둠", m.roomy, ""); m.roomy = false

        // 줄이 둘까지는 그대로
        let song = dir.appendingPathComponent("shelf-song.wav"); try MusicTest.tone(song, 500, 12) { 0.2 + 0.6 * abs(sin($0 * 3)) }
        let said: [(Double, [String])] = [(0.4, ["먼저", "이번", "주", "매출부터", "볼게요"]), (3.2, ["새로", "들어온", "주문을", "누르면"]), (5.6, ["손님이", "남긴", "말이", "보입니다"])]
        m.edit { m.captions = said.map { l in Caption(file: nil, words: l.1.enumerated().map { Caption.Word($1, l.0 + Double($0) * 0.4, l.0 + Double($0) * 0.4 + 0.38) }) } }
        m.setZoom(true); if m.zooms.isEmpty { m.insertZoom() }; await nap(400)
        check("줄이 둘이면 얇게 하지 않음", m.lanes == [.zoom, .caption] && !m.folds, "\(m.lanes)"); let two = m.strip.minY
        m.addSound(song, at: nil); for _ in 0..<SelfTest.patient(150) where m.tune == nil { await nap(20) }
        await nap(500); let three = m.strip.minY
        check("셋째 줄이 생겨도 영상이 작아지지 않음", m.folds && m.openLane == .music && three >= two && three - two < 9, "\(two) \(three)")
        m.addEffect(Sfx.of("tone-whoosh-medium-medium")!, at: 2); m.addEffect(Sfx.of("tone-props-doorbell")!, at: 7); for _ in 0..<SelfTest.patient(150) where m.effects.count < 2 { await nap(20) }
        m.open(nil); m.dropPick(); await nap(700); let base = m.strip.minY
        check("새로 넣은 줄이 펼쳐짐", m.lanes == [.zoom, .caption, .music, .effect] && m.openLane == .effect && abs(three - base - 13) < 0.5, "\(three) \(base)"); snap("effect")

        // 고르거나 패널을 열면 그 줄로
        m.pickCaption(m.shownCaptions[1].id); await nap(400); snap("caption")
        check("고른 줄이 펼쳐지고 높이는 그대로", m.openLane == .caption && m.strip.minY == base, "\(m.strip.minY)")
        m.dropPick(); m.open(.zoom); await nap(300); check("줌 패널을 열면 줌 줄", m.openLane == .zoom, "")
        m.open(.note); await nap(200); check("글 패널의 자막 쪽이면 자막 줄", m.openLane == .caption, "\(m.captionTab)")
        m.open(.sound); m.layer = .music; await nap(200); check("소리 패널에서 음악을 펼치면 음악 줄", m.openLane == .music, ""); m.layer = nil
        m.open(.backdrop); await nap(200); check("줄이 없는 패널은 펼친 줄을 바꾸지 않음", m.openLane == .music, "")
        m.open(nil); m.dropPick(); m.lane = .caption; await nap(500)

        // 자리 셈
        let all = m.lanes, tall = LaneShelf.height(all.count, folds: true), at = { (y: CGFloat) in LaneShelf.lane(at: y, all, open: .caption, folds: true) }
        check("높이마다 맞는 줄", at(6) == .zoom && at(14) == .caption && at(46) == .caption && at(48) == .music && at(62) == .effect && at(-1) == nil && at(tall + 1) == nil, "")
        // 누른 줄이 펼쳐져도 포인터는 늘 그 줄 위에 있다.
        var lost: [String] = []
        for a in all { for b in all where a != b { for y in stride(from: CGFloat(0.5), to: tall, by: 1) where LaneShelf.lane(at: y, all, open: a, folds: true) == b && LaneShelf.lane(at: y, all, open: b, folds: true) != b { lost.append("\(a)→\(b) \(y)") } } }
        check("펼쳐져도 누른 줄이 손 밑에 있음", lost.isEmpty, lost.prefix(3).joined(separator: ", "))
        let r = m.ruler(m.stripWidth), b = m.bars(.caption, r)
        check("띠의 칸은 펼친 칸과 같은 자리", b.count == m.shownCaptions.count && zip(b, m.shownCaptions).allSatisfy { abs($0.x - r.x($1.start)) < 0.01 } && all.allSatisfy { !m.bars($0, r).isEmpty }, "\(b.count)")

        // 마우스. y는 줄 묶음의 위에서 잰다.
        let left = 14 + PlayButton.width + 10
        func event(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: CGPoint(x: left + x, y: StripFoot.height + tall - LaneShelf.gap / 2 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func pad(_ v: NSView) -> Over.Pad? { v as? Over.Pad ?? v.subviews.lazy.compactMap { pad($0) }.first }
        /// 창에 그려진 색으로 줄이 커졌는지 본다. y는 줄 가운데에서 잰다.
        func ink(_ x: CGFloat, _ y: CGFloat) -> [UInt8] {
            snap("ink")
            guard let d = try? Data(contentsOf: dir.appendingPathComponent("shelf-ink.png")), let i = NSBitmapImageRep(data: d)?.cgImage else { return [] }
            let k = CGFloat(i.width) / host.bounds.width
            return EditorTest.pixel(i, Int((left + x) * k), Int((StripFoot.height + tall - LaneShelf.gap / 2 - y) * k)).map { UInt8($0) }
        }
        func hover(_ x: CGFloat, _ y: CGFloat) async {
            guard let pad = pad(host) else { return }
            pad.mouseMoved(with: event(.mouseMoved, x, y)); await nap(350)
        }
        func click(_ x: CGFloat, _ y: CGFloat) async { w.sendEvent(event(.leftMouseDown, x, y)); await nap(30); w.sendEvent(event(.leftMouseUp, x, y)); await nap(400) }
        let fx = m.bars(.effect, r)[0], effects = tall - 6, music = tall - 19
        let calm = ink(300, music + 9); await hover(300, music); let risen = ink(300, music + 9); snap("hover")
        check("포인터를 올린 줄이 그 자리에서 커짐", calm != risen && risen.count > 2 && risen[1] > risen[0], "\(calm) → \(risen)")
        pad(host)?.mouseExited(with: event(.mouseMoved, 300, -300)); await nap(350); check("나가면 다시 얇아짐", ink(300, music + 9) == calm, "\(ink(300, music + 9))")
        check("올리기만 해서는 펼친 줄이 그대로", m.openLane == .caption && m.strip.minY == base && !m.hasPick, "")
        await hover(fx.x + 6, effects); await click(fx.x + 6, effects); snap("press")
        check("띠의 칸을 누르면 골라지고 펼쳐짐", m.pickedEffect == m.effects[0].id && m.openLane == .effect && m.side == .sound && m.strip.minY == base, "\(String(describing: m.openLane)) \(String(describing: m.side))")
        m.open(nil); m.dropPick(); await nap(500)
        let zooms = m.zooms, gap = stride(from: 0.2, to: 9.5, by: 0.1).first { t in !m.bars(.zoom, r).contains { r.x(t) > $0.x - 8 && r.x(t) < $0.x + $0.w + 8 } } ?? 0.2
        await hover(r.x(gap), 6); await click(r.x(gap), 6)
        check("띠의 빈 곳을 누르면 펼치기만 함", m.openLane == .zoom && m.zooms == zooms, "\(String(describing: m.openLane)) \(m.zooms.count)/\(zooms.count)")
        // 얇은 줄의 칸을 바로 끌기
        let e0 = m.effects[0], from = r.x(m.place(e0)!.at) + 6, steps = m.done.count
        await hover(from, effects); w.sendEvent(event(.leftMouseDown, from, effects)); await nap(30)
        for i in 1...6 { w.sendEvent(event(.leftMouseDragged, from + CGFloat(i) * 15, effects)); await nap(20) }
        w.sendEvent(event(.leftMouseUp, from + 90, effects)); await nap(400)
        let moved = (m.effects.first { $0.id == e0.id }.flatMap { m.place($0)?.at } ?? 0) - m.place(e0)!.at
        check("펼치지 않고 바로 끌어 옮김", abs(moved - 90 * r.per) < 8 * r.per && m.done.count == steps + 1 && m.openLane == .effect, "\(moved) \(90 * r.per)")
        m.undo(); m.open(nil); m.dropPick(); await nap(300)

        // 음악과 효과음이 있을 때 이어 재생
        m.seek(1); await nap(500); let start = m.playhead, leap = await EyeTest.leap(m)
        check("멈췄다 이어도 앞으로 튀지 않음", leap < 0.03 && m.playhead > start + 0.6 && !m.playing, String(format: "%.3f초  %.2f→%.2f", leap, start, m.playhead))
        m.seek(1); await nap(400)

        // 모두 펼치기, 빼기
        m.toggleRoomy(); await nap(500); snap("roomy")
        check("모두 펼치면 줄마다 제 높이", !m.folds && abs(base - m.strip.minY - (LaneShelf.height(4, folds: false) - tall)) < 0.5, "\(base - m.strip.minY)")
        do { let p = CGPoint(x: 14 + PlayButton.width / 2, y: StripFoot.height + LaneShelf.height(4, folds: false) - LaneShelf.gap - 14); for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(40) } }
        await nap(500); check("재생 단추 아래의 접기를 누르면 다시 얇게", m.folds && m.strip.minY == base, "")
        m.lane = .effect; m.removeEffects(); await nap(400); check("펼친 줄이 없어지면 남은 줄이 펼쳐짐", m.openLane == .zoom && m.lanes.count == 3, "\(String(describing: m.openLane))")
        m.stretch(to: 3, at: 200, m.stripWidth); await nap(700); snap("near")
        w.appearance = NSAppearance(named: .aqua); await nap(300); snap("light")
    }
}
