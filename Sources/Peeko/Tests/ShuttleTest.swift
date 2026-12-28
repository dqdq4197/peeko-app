@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// J·K·L로 앞뒤로 훑기와, 고른 것 되풀이해 보기.
@MainActor
enum ShuttleTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("shuttle-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false }
        guard let url = try? await MusicTest.film(dir, "shuttle.mov"), let m = await MovieModel.load(url) else { check("훑기 점검 열기", false, ""); return }
        let host = NSHostingView(rootView: MovieEditorView(model: m, bar: TitleBar(), room: PanelRoom()))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1100, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        let d = m.deck
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("shuttle-\(n).png")) }
        func settle() async { for _ in 0..<SelfTest.patient(400) where d.phase == .preparing { await nap(5) } }
        func key(_ code: UInt16, _ s: String, again: Bool = false, _ f: NSEvent.ModifierFlags = []) -> Bool {
            m.shuttleKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: again, keyCode: code)!)
        }
        /// 재생기가 실제로 가는 빠르기. 바쁜 Mac에서는 재는 동안에도 영상이 많이 가므로, 끝에 닿지 않게 잴 때마다 자리를 정해 준다.
        func speed(at u: Double? = nil) async -> Double { if let u { m.seek(u) }; await settle(); while Deck.clock < d.leaves + 0.05 { await nap(4) }; let a = d.now, h = Deck.clock; while Deck.clock < h + 0.2, m.playing { await nap(4) }; let b = d.now, end = Deck.clock; if !m.playing { print("INFO  재는 동안 영상이 끝남 \(a) \(b)") }; return (b - a) / (end - h) }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.12 * max(1, abs(b)) }
        await settle()

        // 앞으로: 누를 때마다 두 배. 한글 입력 상태의 글자로 보낸다.
        m.seek(1); let took = key(37, "ㅣ"), one = await speed(); _ = key(37, "ㅣ"); let two = await speed(at: 1), heard = !d.bench.film.isMuted
        for _ in 0..<5 { _ = key(37, "ㅣ", again: true) }; let held = d.pace; _ = key(37, "ㅣ"); let four = await speed(at: 1), hushed = d.bench.film.isMuted
        check("L을 누를 때마다 빨라짐", took && near(one, 1) && near(two, 2) && near(four, 4) && m.gait == 4, String(format: "%.2f %.2f %.2f", one, two, four))
        check("누르고 있어도 저절로 빨라지지 않음", held == 2, "\(held)")
        check("두 배까지는 소리가 나고 그 위는 조용함", heard && hushed, "\(heard) \(hushed)")
        snap("fast")
        // 거꾸로 돌아선다.
        m.stopPlaying(); m.seek(9); m.shuttle(1); await settle(); _ = key(38, "ㅓ"); let back = await speed(); _ = key(38, "ㅓ"); let back2 = await speed(at: 9), mute = d.bench.film.isMuted
        check("J는 바로 돌아서서 거꾸로 감", near(back, -1) && near(back2, -2) && mute && m.playing, String(format: "%.2f %.2f", back, back2)); snap("back")
        // 돌아서거나 빨라지는 순간에 때가 튀지 않는다. 재생기가 가던 쪽으로 더 가 버리면 여기서 드러난다.
        var slip = 0.0
        for (from, to) in [(1.0, -1.0), (-1, 1), (1, 1), (-1, -1)] {
            m.stopPlaying(); m.seek(5); m.shuttle(from); await settle(); await nap(200)
            let a = d.now, h = Deck.clock; m.shuttle(to); let p = d.pace
            while Deck.clock < h + 0.4 { await nap(4); let gone = max(0, Deck.clock - h - Deck.lead); slip = max(slip, abs(d.now - a - p * gone) / abs(p)) }
        }
        check("돌아서거나 빨라질 때 때가 튀지 않음", slip < 0.04, String(format: "%.3f초", slip)); m.stopPlaying(); m.seek(6); m.shuttle(-1); await settle(); await nap(100)
        _ = key(40, "ㅏ"); let rest = d.now; await settle(); await nap(80)
        check("K는 그 자리에 멈추고 빠르기를 되돌림", !m.playing && m.gait == 1 && d.phase == .set && abs(d.now - rest) < 0.05 && !d.bench.film.isMuted, "\(d.now - rest)")
        m.togglePlay(); let plain = await speed(); m.togglePlay(); check("다시 재생하면 보통 빠르기", near(plain, 1), "\(plain)")
        m.seek(0.7); await settle(); m.shuttle(-1); for _ in 0..<SelfTest.patient(200) where m.playing { await nap(10) }; await settle()
        check("거꾸로 가다 처음에 닿으면 멈춤", !m.playing && d.now < 0.05 && m.time < 0.05, "\(d.now)")
        m.shuttle(-1); check("처음에서는 더 거꾸로 가지 않음", !m.playing, "")
        m.seek(m.trim.end); await settle(); m.shuttle(-1); let tail = await speed(); m.stopPlaying(); check("끝에서 거꾸로 볼 수 있음", near(tail, -1), "\(tail)")
        m.seek(m.trim.end); m.shuttle(1); await settle(); await nap(100); check("끝에서 L은 처음부터", d.now < 2 && m.playing, "\(d.now)"); m.stopPlaying()
        // 준비가 끝나기 전에 바꿔도 떠날 때 그 빠르기로 간다.
        m.seek(2); m.shuttle(1); m.shuttle(1); let kept = d.phase == .preparing, quick = await speed(); m.stopPlaying(); check("준비 중에 거듭 눌러도 잊지 않음", kept && near(quick, 2), "\(quick)")
        let field = NSTextField(string: "글"); host.addSubview(field); w.makeFirstResponder(field)
        check("글자를 쓰거나 다른 글쇠와 함께면 듣지 않음", !key(37, "l") && !m.playing && { w.makeFirstResponder(nil); return !key(37, "l", .command) }(), ""); field.removeFromSuperview()

        // 고른 조각만 되풀이한다.
        m.seek(3); m.split(); m.seek(4.2); m.split(); m.pickClip(m.reel.clips[1].id); await settle()
        let r = m.pickedStretch; check("고른 조각의 구간", abs(r.lowerBound - 3) < 0.02 && abs(r.upperBound - 4.2) < 0.02, "\(r)")
        m.seek(8); _ = key(44, "/"); var turns = 0, out = 0.0, last = r.lowerBound
        let until = Date().addingTimeInterval(4.2)
        while Date() < until { await nap(12); let t = d.now; if t < last - 0.5 { turns += 1; if turns == 1 { snap("loop") } }; out = max(out, r.lowerBound - t, t - r.upperBound); last = t }
        check("고른 조각만 되풀이함", turns >= 2 && out < 0.05 && m.playing && m.looping, "\(turns)바퀴, 벗어남 \(out)")
        m.shuttle(1); let loop2 = m.looping && d.pace == 2; await settle(); m.seek(6); await settle(); await nap(150)
        check("되풀이하며 빠르게 보고, 밖을 누르면 거기서 이어 감", loop2 && !m.looping && m.playing && d.now > 6, "\(d.now)")
        m.stopPlaying(); m.replay(); await settle(); m.togglePlay(); check("스페이스로 멈춤", !m.playing && !m.looping, "")
        m.replay(); await settle(); m.replay(); check("/를 다시 누르면 멈춤", !m.playing && !m.looping, "")
        // 되풀이하다 멈춘 뒤에는 구간이 남지 않는다.
        m.seek(4); m.togglePlay(); await settle(); await nap(500); check("멈춘 뒤에는 구간을 넘어 재생함", d.now > 4.25 && m.playing, "\(d.now)"); m.stopPlaying()

        // 줌을 고르면 그 줌만, 아무것도 고르지 않으면 전체다.
        m.setZoom(true); m.edit { m.zooms = [Zoom(start: 5, end: 6.5, scale: 1.8, stops: [.init(t: 5, x: 0.5, y: 0.5)])] }; m.dropPick(); m.pick(m.zooms[0].id); let z = m.pickedStretch
        m.dropPick(); let all = m.pickedStretch
        check("줌을 고르면 줌만, 없으면 전체", abs(z.lowerBound - 5) < 0.02 && abs(z.upperBound - 6.5) < 0.02 && all.lowerBound == m.trim.start && all.upperBound == m.trim.end, "\(z) \(all)")
        // 되풀이하는 동안 길이를 바꾸면 다음 바퀴부터 따른다.
        m.pick(m.zooms[0].id); m.replay(); await settle(); m.zooms[0].end = 5.8; var most = 0.0; let begun = Date()
        while Date() < begun.addingTimeInterval(3.2) { await nap(12); if Date() > begun.addingTimeInterval(1.9) { most = max(most, d.now) } }
        check("되풀이하는 동안 길이를 바꾸면 따라감", m.looping && most < 5.85 && most > 5.5, "\(most)"); m.stopPlaying(); m.dropPick()

        // 늘린 시간 줄은 거꾸로 갈 때도 재생선을 따라 흐른다.
        m.stretch(to: 5, at: m.stripWidth / 2, m.stripWidth); m.seek(8); await nap(400); m.shuttle(-1); m.shuttle(-1); await settle(); var lost = 0
        for _ in 0..<60 { await nap(30); if !m.ruler(m.stripWidth).shows(m.reel.joined(m.time)) { lost += 1 } }
        check("늘린 시간 줄이 거꾸로도 따라 흐름", lost <= 2 && m.reel.joined(m.time) < 6, "\(lost) \(m.time)"); m.stopPlaying(); m.stretchNone()
        w.appearance = NSAppearance(named: .darkAqua); m.seek(9.6); await nap(300); m.pickClip(m.reel.clips.last!.id); m.replay(); m.shuttle(1); await settle(); await nap(500); snap("edge-dark"); m.stopPlaying()
    }
}
