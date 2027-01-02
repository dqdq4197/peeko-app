@testable import PeekoCore
import AVFoundation
import AppKit

/// 재생을 맡은 Deck이 어떤 순서로 만져도 약속을 지키는지.
@MainActor
enum DeckTest {
    private struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("deck-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false }
        guard let url = try? await MusicTest.film(dir, "deck.mov"), let m = await MovieModel.load(url) else { check("재생 점검 열기", false, ""); return }
        defer { m.close() }
        let d = m.deck
        func settle() async -> Bool { for _ in 0..<SelfTest.patient(400) where d.phase == .preparing { await nap(5) }; return d.phase != .preparing }
        check("열면 바로 재생할 준비를 함", await settle() && d.phase == .set && !m.playing, "")

        // 준비가 끝나기 전에 눌러도 잊지 않는다.
        m.seek(2); m.togglePlay(); let kept = m.playing && d.phase == .preparing; _ = await settle(); await nap(250)
        check("준비 중에 눌러도 이어서 재생함", kept && d.rolling && m.playing && d.now > 2, "\(d.now)")
        // 재생기는 컴퓨터의 시계로 흐른다. 옮긴 뒤 실제로 지난 때보다 앞서 있으면 건너뛴 것이다.
        var left = Deck.clock; func ahead(_ from: Double) -> Double { let t = d.now; return t - from - (Deck.clock - left) }
        m.seek(4); let on = m.playing && d.now == 4; _ = await settle(); await nap(200)
        check("재생하다 옮기면 그 자리에서 이어 감", on && d.rolling && d.now > 4 && ahead(4) < 0.03, "\(d.now) \(ahead(4))")
        m.togglePlay(); m.togglePlay(); m.togglePlay(); _ = await settle()
        check("빨리 여러 번 눌러도 마지막 뜻대로", !m.playing && d.phase == .set && !d.wants && d.bench.film.rate == 0, "")
        m.seek(m.trim.end - 0.25); m.togglePlay(); for _ in 0..<SelfTest.patient(200) where m.playing { await nap(10) }; _ = await settle()
        check("끝에 닿으면 멈추고 준비됨", !m.playing && d.phase == .set && abs(d.now - m.trim.end) < 0.1, "\(d.now)")
        left = Deck.clock; m.togglePlay(); _ = await settle(); await nap(150); check("끝에서 누르면 처음부터", d.rolling && d.now > 0 && ahead(0) < 0.03, "\(d.now) \(ahead(0))"); m.stopPlaying(); _ = await settle()

        // 멈췄다 이을 때 자리가 이어진다.
        var worst = 0.0
        for i in 0..<8 { let a = d.now; m.togglePlay(); let b = d.now; await nap([180, 60, 320, 20][i % 4]); m.togglePlay(); worst = max(worst, abs(b - a)); if i % 2 == 0 { _ = await settle() } }
        _ = await settle(); check("멈춘 자리에서 그대로 이어짐", worst < 0.001, "\(worst)")

        // 아무렇게나 만진다. 어떤 순서에서도 아래의 약속이 지켜져야 한다.
        var dice = Dice(s: 20261225), wrong: [String] = [], did: [String] = [], steps = 0
        func hold(_ ok: Bool, _ what: String) { if !ok, wrong.count < 6 { wrong.append("\(what) ← \(did.suffix(4).joined(separator: ", "))") } }
        let end = Date().addingTimeInterval(16)
        while Date() < end {
            steps += 1
            let n = Int.random(in: 0..<18, using: &dice), u = Double.random(in: 0..<m.duration, using: &dice)
            switch n {
            case 0...4: did.append("재생/멈춤"); m.togglePlay()
            case 5, 6: did.append(String(format: "옮기기 %.2f", u)); m.seek(u)
            case 7: did.append("이어 옮기기"); for k in 0..<6 { m.seek(min(m.duration, u + Double(k) * 0.05)); await nap(4) }
            case 8: did.append("나누기"); m.split()
            case 9: did.append("조각 빼기"); if m.reel.clips.count > 2 { m.removeClip(m.reel.clips[1].id) }
            case 10: did.append("효과음"); m.addEffect(Sfx.of("tone-click-mouse-medium")!, at: u)
            case 11: did.append("빠르게"); if let c = m.reel.clips.first { m.setRate(c.id, c.rate == 1 ? 2 : 1) }
            case 14, 15: let way = n == 14 ? 1.0 : -1; did.append(way > 0 ? "앞으로" : "거꾸로"); m.shuttle(way)
            case 16: did.append("되풀이"); m.pickClip(m.reel.clips.randomElement(using: &dice)?.id); m.replay()
            case 17: did.append("놓기"); m.dropPick()
            case 12: did.append("취소"); if m.canUndo { m.undo() }
            default: did.append("다시"); if m.canRedo { m.redo() }
            }
            hold(m.playing == d.wants, "단추와 뜻이 다름"); hold(m.gait == d.pace && m.looping == (d.over != nil) && (d.wants || d.pace == 1 && d.over == nil), "빠르기나 되풀이가 다름")
            if Int.random(in: 0..<3, using: &dice) == 0 { continue }
            // 재생하는 동안 때가 고르게 간다.
            var h = Deck.clock, t = d.now, load = d.loads, was = d.rolling, pace = d.pace, loops = d.over != nil
            for _ in 0..<Int.random(in: 2..<30, using: &dice) {
                await nap(6); let q = Deck.clock, a = d.now, b = Deck.clock
                if was, d.rolling, load == d.loads, pace == d.pace, !loops { let p = pace < 0 ? -1.0 : 1, far = (a - t) * p, k = abs(pace); hold(far < (b - h) * k + 0.03 * k && far >= -0.001 * k, String(format: "재생 중 %.3f초 튐", (a - t) - (b - h))) }
                t = a; h = q; load = d.loads; was = d.rolling; pace = d.pace; loops = d.over != nil
            }
            // 멈춘 자리는 마지막으로 보인 자리보다 뒤가 아니다.
            if d.rolling, d.over == nil, Int.random(in: 0..<3, using: &dice) == 0 { let p = d.pace < 0 ? -1.0 : 1, u = d.now; m.togglePlay(); hold((d.at - u) * p >= -0.0001, String(format: "멈추며 %.4f초 물러남", d.at - u)) }
            if Int.random(in: 0..<2, using: &dice) == 0 {
                hold(await settle(), "준비가 끝나지 않음")
                hold(d.wants == d.rolling, "뜻과 하는 일이 다름"); hold(m.playing == d.rolling, "단추와 하는 일이 다름")
                if !d.rolling { let p = d.bench.film.currentTime().seconds; hold(abs(p - d.at) < 0.02 && d.bench.film.rate == 0, String(format: "멈춘 자리가 다름 %.3f %.3f", p, d.at)); hold(abs(m.reel.joined(m.time) - d.at) < 0.02, String(format: "재생선이 다른 곳에 있음 %.3f %.3f", m.reel.joined(m.time), d.at)) }
            }
        }
        check("아무렇게나 만져도 약속을 지킴", wrong.isEmpty, "\(steps)번  " + wrong.joined(separator: " | "))
        m.stopPlaying(); while m.canUndo { m.undo() }; _ = await settle(); check("모두 되돌려도 재생할 준비가 됨", d.phase == .set && m.reel.isWhole, "")
    }
}
