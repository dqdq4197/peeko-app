@testable import PeekoCore
import AVFoundation
import SwiftUI

/// 긴 영상에서도 빠르게 바꾼 셈이 하나씩 더해 보는 셈과 같은 답을 내는지.
@MainActor
enum ScaleTest {
    private struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
    /// 처음부터 하나씩 더하는 쉬운 셈.
    private struct Plain {
        let runs: [Clip], clips: [Clip]
        func joined(_ t: Double) -> Double {
            var at = 0.0
            for r in runs { if t < r.start { return at }; if t <= r.end { return r.rate == 1 && at == r.start ? t : at + (t - r.start) / r.rate }; at += r.length }
            return at
        }
        func source(_ u: Double, before: Bool) -> Double {
            var at = 0.0
            for (i, r) in runs.enumerated() {
                let end = at + r.length
                if i == runs.count - 1 { let long = r.end; return r.rate == 1 && at == r.start ? min(long, max(r.start, u)) : min(long, max(r.start, r.start + (u - at) * r.rate)) }
                if (before ? u <= end : u < end - 1e-6) { return r.rate == 1 && at == r.start ? max(0, u) : min(r.end, max(r.start, r.start + (u - at) * r.rate)) }
                at = end
            }
            return 0
        }
        func isCut(_ t: Double) -> Bool { !runs.contains { t >= $0.start && t <= $0.end } }
        func index(_ t: Double) -> Int? { clips.firstIndex { t >= $0.start && t < $0.end } }
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        var dice = Dice(s: 7), wrong = "", looked = 0
        for round in 0..<40 {
            let long = Double.random(in: 5...4000, using: &dice); var r = Reel(duration: long)
            for _ in 0..<Int.random(in: 0...60, using: &dice) {
                let t = Double.random(in: 0...long, using: &dice), c = r.clips.randomElement(using: &dice)!
                switch Int.random(in: 0..<8, using: &dice) {
                case 0...3: r.split(t)
                case 4: if r.clips.count > 2 { r.remove(c.id) }
                case 5: r.setRate(c.id, [1, 1.5, 2, 4].randomElement(using: &dice)!)
                case 6: r.hold(at: t, 1.5)
                default: if Bool.random(using: &dice) { r.setStart(r.clips[0].start + 0.3) } else { r.restore(after: Int.random(in: 0..<max(1, r.clips.count - 1), using: &dice)) }
                }
            }
            let p = Plain(runs: r.runs, clips: r.clips), whole = r.runs.reduce(0) { $0 + $1.length }
            if abs(whole - r.total) > 1e-9 || r != Reel(duration: long, clips: r.clips) { wrong = "전체 \(round)" }
            let again = Reel(duration: long, clips: r.clips)
            if again.runs != r.runs || again.total != r.total || again.joined(long * 0.7) != r.joined(long * 0.7) { wrong = "다시 열기 \(round)" }
            // 아무 때나와, 잘린 바로 그 자리와 그 언저리.
            var spots = (0..<60).map { _ in Double.random(in: -1...(long + 1), using: &dice) }
            for c in r.clips { spots += [c.start, c.end, c.start - 1e-7, c.end + 1e-7] }
            for t in spots {
                looked += 1; let u = p.joined(t)
                if abs(r.joined(t) - u) > 1e-9 || r.isCut(t) != p.isCut(t) || r.index(at: t) != p.index(t) { wrong = "\(round) 때 \(t): \(r.joined(t)) \(u)" }
                for b in [false, true] where abs(r.source(u, before: b) - p.source(u, before: b)) > 1e-9 { wrong = "\(round) 이은 때 \(u): \(r.source(u, before: b)) \(p.source(u, before: b))" }
            }
        }
        check("조각이 많아도 때를 옮기는 셈이 같음", wrong.isEmpty, wrong.isEmpty ? "\(looked)곳" : wrong)

        // 좁은 칸을 이어도 덮는 자리가 달라지지 않는다.
        var x: CGFloat = 0; let bars = (0..<3000).map { i -> MovieModel.Bar in x += CGFloat.random(in: 0.05...1.6, using: &dice); return .init(x: x, w: CGFloat.random(in: 0.05...0.8, using: &dice), faint: i > 2000) }
        let few = Crowd.join(bars)
        check("칸이 수천 개여도 줄 너비만큼만 그림", CGFloat(few.count) < x + 2 && bars.allSatisfy { b in few.contains { $0.x <= b.x + 0.001 && $0.x + $0.w >= b.x + b.w - 0.001 && $0.faint == b.faint } }, "\(bars.count) → \(few.count)")
        struct Item: Identifiable { let id: Int }
        let seats = (0..<200).map { Crowd.Seat(item: Item(id: $0), x: CGFloat($0) * 6, w: $0 % 50 == 0 ? 12 : 4) }, cut = Crowd.split(seats) { $0.id == 7 }
        check("고른 칸과 넓은 칸은 따로 보임", cut.seats.map(\.id) == [0, 7, 50, 100, 150] && !cut.bars.isEmpty && Crowd.split(Array(seats.prefix(60))) { _ in false }.seats.count == 60, "\(cut.seats.map(\.id))")

        // 뒤에서 적어도, 읽으면 언제나 마지막에 고친 것이 나온다.
        guard let url = try? await MusicTest.film(dir, "scale.mov") else { check("긴 영상 점검 열기", false, ""); return }
        var last = MovieNote.Work(); var kept = true
        for i in 1...40 { last.captions = [Caption(words: [Caption.Word("고침\(i)", 0.1, 0.5)])]; MovieNote.setWork(last, url); if i % 9 == 0, MovieNote.work(url, duration: 6)?.captions?.first?.words.first?.text != "고침\(i)" { kept = false } }
        MovieNote.flush()
        check("뒤에서 적어도 마지막 고침이 남음", kept && MovieNote.work(url, duration: 6)?.captions?.first?.words.first?.text == "고침40", "")

        if let s = try? LongSound() {
            let d = (0..<50_000).map { Int16(truncatingIfNeeded: $0 * 37) }; try? s.add(d); try? s.add(Array(d.reversed())); try? s.seal()
            check("파일에 둔 긴 소리가 그대로임", s.count == 100_000 && Array(s[0..<50_000]) == d && Array(s[50_000..<100_000]) == d.reversed(), "")
        } else { check("파일에 둔 긴 소리가 그대로임", false, "열지 못함") }

        // 화면이 자기가 읽은 값에만 반응하는지. 때가 흘러도 줌 줄은 그대로 있어야 한다.
        guard let m = await MovieModel.load(url) else { check("긴 영상 점검 열기", false, ""); return }
        defer { m.close() }
        final class Told { var n = 0 }
        let told = Told()
        func watch() { withObservationTracking { _ = (m.zooms, m.reel, m.litZoom) } onChange: { MainActor.assumeIsolated { told.n += 1 } } }
        watch(); for i in 1...20 { m.seek(Double(i) * 0.1) }; let quiet = told.n
        m.edit { m.reel.split(3) }
        check("때가 흘러도 줄을 다시 그리지 않고, 고치면 그림", quiet == 0 && told.n == 1, "\(quiet) \(told.n)")
        // 조각을 고치면 셈해 둔 글과 줌도 따라 바뀐다.
        m.zoomOn = true; m.zooms = [Zoom(start: 4, end: 5.5, stops: [.init(t: 4, x: 0.5, y: 0.5)])]; m.notes = [Note(start: 4, end: 5.5, text: "글")]; m.captions = [Caption(words: [Caption.Word("말", 4, 5)])]
        let a = (m.joinedZooms.first?.start, m.joinedNotes.first?.start, m.shownCaptions.first?.start)
        m.edit { m.reel.split(2); m.reel.remove(m.reel.clips[1].id) }
        let b = (m.joinedZooms.first?.start, m.joinedNotes.first?.start, m.shownCaptions.first?.start), moved = m.reel.joined(4)
        check("앞의 조각을 지우면 줌과 글과 자막이 함께 당겨짐", a.0 == 4 && a.1 == 4 && a.2.map { abs($0 - 4) < 0.3 } == true && moved < 3.5 && b.0 == moved && b.1 == moved && b.2.map { abs($0 - moved) < 0.3 } == true, "\(a) \(b) \(moved)")
    }
}
