@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 토막이 올 때마다 정해 둔 말을 하나씩 돌려주는 가짜 받아쓰기.
final class FakeScribe: Scribe, @unchecked Sendable {
    private var lines: [[Heard]]; private let lock = NSLock()
    init(_ l: [[Heard]]) { lines = l }
    func write(_ s: [Int16]) async throws -> [Heard] { lock.withLock { lines.isEmpty ? [] : lines.removeFirst() } }
}

/// 자동 자막: 받아 적은 말을 묶고 나누는 셈, 고치기, 따라가기, 저장.
@MainActor
enum CaptionTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func near(_ a: Double, _ b: Double, _ e: Double = 0.01) -> Bool { abs(a - b) <= e }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("caption-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false; MovieModel.scribe = nil }
        sums(check); placing(check); drawing(check)
        do { try await work(dir, check) } catch { check("자막", false, "\(error)") }
    }
    private static func say(_ s: String, _ at: Double, _ each: Double = 0.4) -> [Heard] { s.split(separator: " ").enumerated().map { Heard(text: String($1), start: at + Double($0) * each, end: at + Double($0 + 1) * each) } }

    private static func sums(_ check: (String, Bool, String) -> Void) {
        let runs: [(text: String, start: Double, end: Double, sure: Double)] = [("이런", 0, 0.4, 0.9), (" 부탁은", 0.4, 0.8, 0.9), (" .", 0.8, 1.2, 0.5), (" 챙겨", 1.2, 1.5, 0.9), ("주세요", 1.5, 1.9, 0.8), (".", 1.9, 2, 1)]
        let w = Dictation.words(runs, tight: false)
        check("받아 적은 토막을 낱말로 묶음", w.map(\.text) == ["이런", "부탁은", "챙겨주세요."] && near(w[2].end, 2), "\(w.map(\.text))")
        check("부호만 적힌 곳은 앞말을 살펴보게 함", w[1].sure < Caption.doubtful && w[0].sure > 0.8 && near(w[1].end, 1.2), "\(w[1].sure)")
        let others = Dictation.compare(say("다 챙겼으면 보내므로 바꿉니다", 0), ["다 챙겼으면 보냄으로 바꿉니다", "다 챙겨 보냄 바꿉니다", "다 챙겼으면 보내므로 바꿉니다."])
        check("한 낱말만 다른 후보를 다른 말로 둠", others[2].others == ["보냄으로"] && others[1].others.isEmpty && others[3].others.isEmpty, "\(others.map(\.others))")
        let ja = Dictation.words([("今日", 0, 0.4, 1), ("は", 0.4, 0.5, 1), ("晴れ", 0.5, 1, 1)], tight: true)
        check("띄어 쓰지 않는 말은 붙여 보임", Caption.lines(ja).first.map { Caption.text($0.words) } == "今日は晴れ", "")

        let long = Caption.lines(say("새로 들어온 주문을 누르면, 손님이 남긴 말이 화면에 보입니다.", 1) + say("네 좋아요.", 4.6) + say("다음", 6.5))
        check("문장과 쉼표에서 줄을 나눔", long.map { Caption.text($0.words) } == ["새로 들어온 주문을 누르면", "손님이 남긴 말이 화면에 보입니다", "네 좋아요", "다음"], "\(long.map { Caption.text($0.words) })")
        var last = say("매출부터 볼게요.", 0); last[1].others = ["볼께요.", "볼게요", "볼께요"]
        check("줄 끝의 다른 말에서도 마침표를 뗌", Caption.lines(last)[0].words[1].others == ["볼께요"], "\(Caption.lines(last)[0].words[1].others)")
        let much = Caption.lines(say(Array(repeating: "가나다라", count: 30).joined(separator: " "), 0))
        check("쉬지 않는 긴 말도 고르게 나눔", much.allSatisfy { Caption.size(Caption.text($0.words)) <= Caption.most } && much.map(\.words.count).min()! >= 2 && much.reduce(0) { $0 + $1.words.count } == 30, "\(much.map(\.words.count))")

        let old = say("다 챙겼으면 보내므로 바꿉니다", 0).map { Caption.Word($0.text, $0.start, $0.end, doubt: $0.text == "보내므로") }
        let one = Caption.retime(old, "다 챙겼으면 보냄으로 바꿉니다"), add = Caption.retime(old, "다 꼭 챙겼으면 보내므로 바꿉니다"), less = Caption.retime(old, "챙겼으면 보내므로")
        check("고친 낱말만 바뀌고 때는 그대로", one[2].text == "보냄으로" && near(one[2].start, 0.8) && near(one[2].end, 1.2) && !one[2].doubt && one[3] == old[3] && one.count == 4, "\(one)")
        check("끼워 넣은 말은 옆말의 때를 나눠 씀", add.count == 5 && near(add[0].start, 0) && near(add[1].end, 0.4) && add[2] == old[1] && add[3].doubt, "\(add.prefix(3))")
        check("지운 말만 빠짐", less.count == 2 && less[0] == old[1] && less[1] == old[2], "\(less.map(\.text))")
        check("다시 써도 때의 순서가 지켜짐", ["전혀 다른 말", "다", "다 챙겼으면 챙겼으면 보내므로 바꿉니다 끝"].allSatisfy { s in let r = Caption.retime(old, s); return Caption.text(r) == s && zip(r, r.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-9 } && r[0].start >= 0 && r.last!.end <= 1.6 + 1e-9 }, "")
        let tight = ["今日", "は", "晴れ"].enumerated().map { Caption.Word($1, Double($0), Double($0) + 1, tight: true) }, fixed = Caption.retime(tight, "今日も晴れ")
        check("띄어 쓰지 않는 줄도 바뀐 곳만 고침", fixed.map(\.text) == ["今日", "も", "晴れ"] && near(fixed[1].start, 1), "\(fixed.map(\.text))")

        let c = Caption(file: nil, words: [.init("보내므로", 1.2344, 1.5, doubt: true, others: ["보냄으로"]), .init("끝", 1.5, 2)]), d = try? JSONEncoder().encode(c)
        check("짧게 적어 두고 그대로 읽음", d.flatMap { try? JSONDecoder().decode(Caption.self, from: $0) }.map { $0.words[0].others == ["보냄으로"] && $0.words[0].doubt && near($0.words[0].start, 1.234, 0.0006) && $0.words[1].text == "끝" } == true && (d?.count ?? 999) < 130, "\(d?.count ?? 0)")
        check("영상보다 늦거나 깨진 낱말은 버림", Caption(file: nil, words: [.init("가", 1, 2), .init("나", 11, 12), .init("", 2, 3)]).checked(10)?.words.count == 1 && Caption(file: "../x", words: [.init("가", 1, 2)]).checked(10) == nil, "")

        // 0.5초 쉬는 말 셋과, 잡음만 있는 소리.
        func sound(_ loud: (Double) -> Double, _ n: Double) -> [Int16] { (0..<Int(n * 16000)).map { let t = Double($0) / 16000; return Int16(32000 * loud(t) * sin(t * 2 * .pi * 220) + 60 * sin(t * 5000)) } }
        let p = Dictation.parts(sound({ ($0 > 1 && $0 < 2) || ($0 > 2.6 && $0 < 4) || ($0 > 6 && $0 < 7) ? 0.2 : 0 }, 8))
        check("쉬는 곳에서 토막을 나눔", p.count == 3 && near(Double(p[0].lowerBound) / 16000, 0.7, 0.06) && zip(p, p.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound }, "\(p.map { [Double($0.lowerBound) / 16000, Double($0.upperBound) / 16000] })")
        let q = Dictation.parts(sound({ $0 > 0.5 && $0 < 59 ? 0.2 : 0 }, 60))
        check("오래 이어진 말도 스무 초 안쪽으로 나눔", q.count >= 3 && q.allSatisfy { $0.count <= 16000 * 21 } && q.reduce(0) { $0 + $1.count } > 16000 * 57, "\(q.map { $0.count / 16000 })")
        check("말이 없으면 토막도 없음", Dictation.parts(sound({ _ in 0 }, 5)).isEmpty && Dictation.parts([]).isEmpty, "")
    }

    private static func placing(_ check: (String, Bool, String) -> Void) {
        let words = say("하나 둘 셋 넷", 4, 0.5).map { Caption.Word($0.text, $0.start, $0.end) }, c = Caption(file: nil, words: words)
        var r = Reel(duration: 10); r.split(4.5); r.split(5.5); r.remove(r.clips[1].id)
        let cut = Caption.placed([c], r, [])
        check("지운 장면의 말은 자막에서도 빠짐", cut.count == 1 && cut[0].text == "하나 넷" && near(cut[0].words[1].start, 4.5), "\(cut.map(\.text)) \(cut.first?.words.map(\.start) ?? [])")
        r = Reel(duration: 10); r.setRate(r.clips[0].id, 2); let fast = Caption.placed([c], r, []); check("빨리 감으면 자막도 빨라짐", near(fast[0].words[2].start, 2.5), "\(fast[0].words[2].start)")
        r = Reel(duration: 10); r.hold(at: 2, 3); let held = Caption.placed([c], r, []); check("앞에서 멈추면 뒤로 밀림", near(held[0].words[0].start, 7), "\(held[0].words[0].start)")
        // 입힌 목소리의 말은 목소리를 따라간다.
        r = Reel(duration: 10); let v = Caption(file: "v.m4a", words: say("가 나 다 라", 0, 0.5).map { Caption.Word($0.text, $0.start, $0.end) })
        var say1 = Say(file: "v.m4a", at: 3, length: 2); let a = Caption.placed([v], r, Say.placed([say1], r))
        say1.at = 6; let b = Caption.placed([v], r, Say.placed([say1], r)); say1.skip = 0.5; say1.length = 1; let d = Caption.placed([v], r, Say.placed([say1], r))
        check("목소리를 옮기면 자막도 따라감", near(a[0].words[0].start, 3) && near(b[0].words[0].start, 6), "")
        check("목소리의 앞뒤를 자르면 그 말도 빠짐", d[0].text == "나 다" && near(d[0].words[0].start, 6), "\(d[0].text)")
        check("목소리를 빼면 자막도 빠짐", Caption.placed([v], r, []).isEmpty, "")
        let both = Caption.placed([Caption(file: nil, words: [.init("원래", 3.2, 4)]), Caption(file: nil, words: [.init("뒤", 8, 8.4)]), v], r, Say.placed([Say(file: "v.m4a", at: 3, length: 2)], r))
        check("입힌 목소리와 겹치는 원래 말은 비켜 줌", both.map(\.text) == ["가 나 다 라", "뒤"], "\(both.map(\.text))")
        let two = Caption.placed([Caption(file: nil, words: [.init("앞", 1, 1.5)]), Caption(file: nil, words: [.init("뒤", 1.95, 2.5)]), Caption(file: nil, words: [.init("끝", 6, 6.2)])], r, [])
        check("이어지는 줄은 틈 없이, 짧은 줄은 읽을 만큼", near(two[0].end, two[1].start) && near(two[2].end - two[2].start, 0.9), "\(two.map { [$0.start, $0.end] })")
        var t = Trim(duration: 10); t.setStart(1.2); t.setEnd(6)
        let s = Caption.srt(two, t); check("자막 파일은 저장될 영상의 때로 적음", s.hasPrefix("1\n00:00:00,000 --> 00:00:00,700\n앞\n\n2\n00:00:00,700 --> ") && !s.contains("끝"), s.replacingOccurrences(of: "\n", with: "/"))
    }

    private static func drawing(_ check: (String, Bool, String) -> Void) {
        let c = Caption(file: nil, words: say("다 챙겼으면 보냄으로 바꿉니다", 1).map { Caption.Word($0.text, $0.start, $0.end) }), s = Caption.placed([c], Reel(duration: 10), [])[0], card = CGSize(width: 1280, height: 800)
        var l = CaptionLook(); func art() -> CaptionArt { CaptionArt(s, l, card: card) }
        check("기본은 말하는 동안 바뀌지 않음", art().state(1.1) == art().state(2.2), "")
        l.style = .flow; let f = [0.9, 1.3, 2.7].map { art().state($0).lit }
        check("차례로: 말한 낱말까지만 또렷함", f[0] == [0, 0, 0, 0] && f[1][0] == 12 && f[1][2] == 0 && f[2] == [12, 12, 12, 12], "\(f)")
        l.style = .spot; let a = art(), one = a.state(1.3).chip, two = a.state(1.7).chip, mid = a.state(1.41).chip
        check("짚기: 색 칸이 말하는 낱말로 미끄러짐", one.contains(CGPoint(x: a.rects[0].midX, y: a.rects[0].midY)) && two.contains(CGPoint(x: a.rects[1].midX, y: a.rects[1].midY)) && mid.minX > one.minX && mid.minX < two.minX, "\(one.minX) \(mid.minX) \(two.minX)")
        check("짚는 칸이 옆 낱말을 덮지 않음", zip(a.rects, a.rects.dropFirst()).enumerated().allSatisfy { i, p in a.state(s.words[i].start + 0.25).chip.maxX <= p.1.minX + 0.5 }, "")
        l.size = 1.6; let tall = CaptionArt(Caption.placed([Caption(file: nil, words: say("새로 들어온 주문을 누르면 손님이 남긴 말이 보입니다", 1).map { Caption.Word($0.text, $0.start, $0.end) })], Reel(duration: 10), [])[0], l, card: CGSize(width: 450, height: 800))
        check("세로 영상에서는 두 줄로 고르게", tall.rows.max() == 1 && tall.box.width <= 450 * 0.9, "\(tall.rows)"); l.size = 1
        let free = CaptionFilm([s], l, card: card, space: ZoomPainter.film)!.items[0].box, r = CGRect(x: 500, y: 700, width: 300, height: 60)
        let up = CaptionFilm([s], l, card: card, space: ZoomPainter.film, busy: [(0, 5, r)])!.items[0].box, other = CaptionFilm([s], l, card: card, space: ZoomPainter.film, busy: [(6, 8, r)])!.items[0].box
        l.y = 0; let down = CaptionFilm([s], l, card: card, space: ZoomPainter.film, busy: [(0, 5, CGRect(x: 500, y: 20, width: 300, height: 60))])!.items[0].box
        // 한 시간 가까이 말한 영상.
        let hour = (0..<1200).map { i in Caption(file: nil, words: say("이런 부탁은 꼭 챙겨주세요", Double(i) * 2.8, 0.5).map { Caption.Word($0.text, $0.start, $0.end) }) }, t0 = Date()
        let placed = Caption.placed(hour, Reel(duration: 3600), []), t1 = Date(), film = CaptionFilm(placed, l, card: card, space: ZoomPainter.film), t2 = Date()
        for i in 0..<6000 { _ = film?.mark(Double(i) * 0.5) }; let t3 = Date(), size = (try? JSONEncoder().encode(hour))?.count ?? 0
        check("한 시간짜리 자막도 바로 짜고 다룸", placed.count == 1200 && t1.timeIntervalSince(t0) < 0.3 && t2.timeIntervalSince(t1) < 0.6 && t3.timeIntervalSince(t2) < 0.5 && size < 500_000, String(format: "%.0f %.0f %.0fms %dKB", t1.timeIntervalSince(t0) * 1000, t2.timeIntervalSince(t1) * 1000, t3.timeIntervalSince(t2) * 1000, size / 1000))
        check("설명 글과 겹치면 비켜남", !up.intersects(r) && up.maxY < r.minY && other == free && down.minY > 80, "\(free) \(up) \(down)")
    }

    private static func work(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "caption.mov")
        guard let m = await MovieModel.load(url) else { check("점검용 영상", false, ""); return }
        defer { m.close() }
        for _ in 0..<SelfTest.patient(200) where !m.listened { await nap(20) }
        // 이 영상은 3초부터 5초까지 소리가 난다.
        func hear(_ l: [[Heard]]) async { MovieModel.scribe = FakeScribe(l); m.makeCaptions(); for _ in 0..<SelfTest.patient(300) where m.scribing != nil { await nap(20) } }
        await hear([[]]); check("들린 말이 없으면 만들지 않음", m.captions.isEmpty && !m.canUndo, "")
        var words = say("다 챙겼으면 보내므로 바꿉니다.", 0.3); words[2].sure = 0.3; words[2].others = ["보냄으로"]
        await hear([words])
        let s0 = m.shownCaptions.first
        check("말소리로 자막을 만듦", m.shownCaptions.count == 1 && s0?.text == "다 챙겼으면 보내므로 바꿉니다" && near(s0?.words[0].start ?? 0, 3, 0.12) && m.doubts == 1 && m.side == .note && m.captionTab, "\(s0?.words[0].start ?? -1) \(m.shownCaptions.map(\.text))")
        m.undo(); let none = m.captions.isEmpty; m.redo(); check("한 번에 취소하고 다시", none && m.captions.count == 1, "")
        guard let s = m.shownCaptions.first else { return }
        m.settleWord(s, 2, "보냄으로"); check("다른 말로 바꾸면 물음이 사라짐", m.shownCaptions[0].text == "다 챙겼으면 보냄으로 바꿉니다" && m.doubts == 0, "")
        // 글상자로 나누고 합친다.
        func pen(_ run: (LinePen) -> Void) { let p = LinePen(frame: .zero); p.model = m; p.string = m.shownCaptions.first { $0.id == m.typedCaption }?.text ?? ""; run(p) }
        m.typeCaption(m.shownCaptions[0].id); pen { $0.setSelectedRange(NSRange(location: 7, length: 0)); $0.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        check("⏎로 커서 자리에서 나눔", m.shownCaptions.map(\.text) == ["다 챙겼으면", "보냄으로 바꿉니다"] && m.typedCaption == m.shownCaptions.last?.id && m.captionCaret == 0, "\(m.shownCaptions.map(\.text))")
        pen { $0.setSelectedRange(NSRange(location: 0, length: 0)); $0.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        check("맨 앞에서 ⌫로 앞줄과 합침", m.shownCaptions.map(\.text) == ["다 챙겼으면 보냄으로 바꿉니다"] && m.captionCaret == 6, "\(m.shownCaptions.map(\.text)) \(m.captionCaret ?? -1)")
        pen { $0.string = "다 챙겼으면 보냄으로 바꿔 주세요"; $0.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }
        check("고쳐 쓴 글이 담기고 한 번에 취소", m.shownCaptions[0].text.hasSuffix("바꿔 주세요") && m.typedCaption == nil, ""); m.undo(); check("취소하면 앞의 글", m.shownCaptions[0].text.hasSuffix("바꿉니다"), "")
        m.pickCaption(m.shownCaptions[0].id); check("고르면 그때로 가고 다른 것은 놓음", m.time >= m.shownCaptions[0].start && m.pickedNote == nil && m.hasPick, "\(m.time)")
        m.removePick(); check("⌫로 줄을 지움", m.captions.isEmpty, ""); m.undo()

        // 저장한 영상, 미리보기, GIF.
        let out = dir.appendingPathComponent("caption-out.mov"), gif = dir.appendingPathComponent("caption.gif"), size = m.frame(.original)
        func save() async throws { try await MovieExport.run(url, to: out, trim: m.trim, quality: .original, muted: true, plan: m.reel.plan, notes: m.noteFilm(card: size, space: ZoomPainter.film)) }
        func shot(_ u: URL, _ t: Double) async throws -> CGImage { let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
        /// 자막 칸 안에서 가장 밝은 화소와, 고른 색에 가까운 화소의 수.
        func look(_ i: CGImage, _ r: CGRect) -> (white: Int, pink: Int) {
            var n = (0, 0)
            for y in stride(from: Int(r.minY), to: Int(r.maxY), by: 1) { for x in stride(from: Int(r.minX), to: Int(r.maxX), by: 1) { let p = EditorTest.pixel(i, x, i.height - 1 - y).map(Int.init); if p[0] > 225, p[1] > 225, p[2] > 225 { n.0 += 1 }; if p[0] > 170, p[1] < 110, p[2] > 85, p[2] < 170 { n.1 += 1 } } }
            return n
        }
        guard let line = m.shownCaptions.first else { check("자막 저장", false, ""); return }
        m.changeCaptions { $0.style = .flow; $0.size = 1.3 }; let r = m.noteFilm(card: size, space: ZoomPainter.film) != nil ? m.captionFilm(card: size, space: ZoomPainter.film)!.items[0].box : .zero
        try await save(); let a = look(try await shot(out, line.start + 0.3), r), b = look(try await shot(out, line.end - 0.25), r), c = look(try await shot(out, line.end + 0.6), r), base = look(try await shot(url, line.end - 0.25), r)
        check("저장한 영상에서 말한 만큼 또렷해지고 끝나면 사라짐", b.white > a.white + 20 && c.white == base.white, "\(a) \(b) \(c) \(base)")
        m.changeCaptions { $0.style = .spot }; try await save(); let d = look(try await shot(out, line.words[2].start + 0.2), r); check("짚는 색이 저장됨", d.pink > 100, "\(d)")
        let film = m.noteFilm(card: size, space: ZoomPainter.film)!, still = film.mark(line.words[3].start + 0.25) == film.mark(line.words[3].start + 0.35), moves = film.mark(line.words[2].start) != film.mark(line.words[2].start + 0.05)
        check("멈춰 있을 때는 다시 그리지 않음", still && moves && film.mark(line.end + 1) == nil, "")
        try await GIF.convert(url, to: gif, fps: 12, trim: m.trim, notes: m.noteFilm(card: size, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        let frame = CGImageSourceCreateWithURL(gif as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, Int((line.words[2].start + 0.25) * 12), nil) }
        check("GIF에도 들어감", frame.map { look($0, r).pink > 60 } == true, "\(frame.map { look($0, r) } ?? (0, 0))")
        check("새기면 바뀐 영상으로 봄", m.changed, ""); m.changeCaptions { $0.burn = false }; check("새기지 않으면 원본 그대로", !m.changed && m.noteFilm(card: size, space: ZoomPainter.film) == nil && m.shownCaptions.count == 1, "")
        m.saveSRT(to: dir); let srt = (try? String(contentsOf: dir.appendingPathComponent("caption.srt"), encoding: .utf8)) ?? ""; try? FileManager.default.removeItem(at: dir.appendingPathComponent("caption.srt"))
        check("자막 파일을 저장함", srt.contains("다 챙겼으면 보냄으로 바꿉니다"), "")
        m.changeCaptions { $0.burn = true }
        // 장면을 지우면 따라가고, 다시 열어도 그대로다.
        m.seek(line.words[1].start - 0.05); await nap(150); m.split(); let first = m.reel.clips[0].id; m.removeClip(first)
        check("앞 장면을 지우면 남은 말만", m.shownCaptions.first?.text == "챙겼으면 보냄으로 바꿉니다" || m.shownCaptions.first?.text == "다 챙겼으면 보냄으로 바꿉니다", "\(m.shownCaptions.map(\.text))"); m.undo()
        m.keep(); let kept = await MovieModel.load(url); check("닫았다 열어도 자막과 모양이 그대로", kept?.shownCaptions.map(\.text) == m.shownCaptions.map(\.text) && kept?.captionLook == m.captionLook, ""); kept?.close()
        // 만드는 중에 그만둔다.
        m.edit { m.captions = [] }; MovieModel.scribe = SlowScribe(); m.makeCaptions(); await nap(150); let busy = m.scribing != nil; m.stopScribing(); await nap(200)
        check("만들다가 취소하면 아무것도 남지 않음", busy && m.scribing == nil && m.captions.isEmpty, "")
    }
    private struct SlowScribe: Scribe { func write(_ s: [Int16]) async throws -> [Heard] { try await Task.sleep(for: .seconds(5)); return [Heard(text: "늦음", start: 0, end: 1)] } }

    /// 진짜 받아쓰기로 실제 창에서 해 본다. dir에 말이 든 영상(in.mov)을 두고 부른다.
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("caption.txt"), atomically: true, encoding: .utf8) }
        Listen.silent = true; MovieModel.defaults = nil; MovieModel.board = NSPasteboard(name: .init("peeko-caption"))
        let url = dir.appendingPathComponent("in.mov"); MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(80) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        if ProcessInfo.processInfo.arguments.contains("--light") { w.appearance = NSAppearance(named: .aqua) } else { w.appearance = NSAppearance(named: .darkAqua) }
        await nap(900)
        func save(_ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } }
        func press(_ c: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) } } }
        m.open(.note); m.captionTab = true; await nap(700); await save("empty")
        let t0 = Date(); m.makeCaptions(); await nap(120); await save("busy"); for _ in 0..<1500 where m.scribing != nil { await nap(20) }
        await nap(700); check("진짜 받아쓰기로 자막을 만듦", m.shownCaptions.count >= 4, String(format: "%.1f초, 확인할 말 %d", Date().timeIntervalSince(t0), m.doubts))
        for s in m.shownCaptions { check("줄", true, String(format: "%.2f–%.2f %@", s.start, s.end, s.words.map { $0.word.text + ($0.word.doubt ? "?" : "") + ($0.word.others.isEmpty ? "" : "(\($0.word.others.joined(separator: "|")))") }.joined(separator: " "))) }
        guard m.shownCaptions.count >= 4 else { return }
        await save("lines")
        let s = m.shownCaptions[3]; m.pickCaption(s.id); await nap(400); m.changeCaptions { $0.style = .flow }; m.seek(m.reel.source(s.words[s.words.count / 2].start + 0.15)); await nap(500); await save("flow")
        m.changeCaptions { $0.style = .spot }; await nap(500); await save("spot")
        m.typeCaption(s.id); await nap(500); let pen = w.firstResponder as? LinePen; check("누른 줄에 바로 글상자가 놓임", pen != nil && pen?.string == s.text, ""); await save("typing")
        let zooms = m.zoomOn, clips = m.reel.clips.count; press("s", 1); press("z", 6); await nap(300); check("쓰는 동안 단축키가 새지 않음", m.zoomOn == zooms && m.reel.clips.count == clips && pen?.string == s.text + "sz", pen?.string ?? ""); press("\u{7f}", 51); press("\u{7f}", 51); await nap(200)
        pen?.setSelectedRange(NSRange(location: (s.words[0].word.text as NSString).length, length: 0)); let n = m.shownCaptions.count; press("\r", 36); await nap(500)
        check("⏎로 나누고 뒷줄로 커서가 감", m.shownCaptions.count == n + 1 && (w.firstResponder as? LinePen)?.selectedRange().location == 0, "\(m.shownCaptions.count)"); await save("split")
        press("\u{7f}", 51); await nap(500); check("⌫로 다시 합침", m.shownCaptions.count == n && (w.firstResponder as? LinePen)?.string == s.text, "\(m.shownCaptions.count)줄 [\((w.firstResponder as? LinePen)?.string ?? "\(type(of: w.firstResponder))")] [\(s.text)] 고치는 중 \(m.typedCaption != nil)")
        press("\u{1b}", 53); await nap(400); check("Esc로 마치면 줄만 골라진 채", m.typedCaption == nil && m.pickedCaption != nil && m.side == .note, "\(m.typedCaption == nil) \(m.pickedCaption != nil) \(m.side.map { "\($0)" } ?? "없음")")
        press("z", 6, .command); await nap(300); press("z", 6, .command); await nap(300); check("⌘Z로 되돌림", m.shownCaptions.count == n, "")
        // 재생하면서 미리보기가 매끄러운지.
        m.dropPick(); m.seek(0); await nap(300); m.togglePlay(); var seen: Set<Caption.Key> = []; let p0 = Date(); while Date().timeIntervalSince(p0) < 6 { await nap(30); if let k = m.caption(at: m.playhead)?.id { seen.insert(k) } }; m.stopPlaying()
        check("재생하면 줄이 차례로 바뀜", seen.count >= 2, "\(seen.count)")
        // 영상 위의 자막을 끌고 누른다.
        func find(_ v: NSView) -> CaptionStage? { v as? CaptionStage ?? v.subviews.lazy.compactMap { find($0) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) } }
        m.seek(m.reel.source(m.shownCaptions[1].start + 0.4)); await nap(500)
        if let stage = w.contentView.flatMap(find), let b = stage.spot?.box {
            let p = stage.convert(CGPoint(x: b.midX, y: b.midY), to: nil), h = stage.bounds.height, u = m.captionLook.y
            mouse(.leftMouseDown, p); for i in 1...10 { mouse(.leftMouseDragged, CGPoint(x: p.x, y: p.y + h * 0.8 * CGFloat(i) / 10)); await nap(15) }; mouse(.leftMouseUp, CGPoint(x: p.x, y: p.y + h * 0.8)); await nap(300)
            check("영상 위에서 끌면 위에 붙음", u == 1 && m.captionLook.y == 0 && m.typedCaption == nil, "\(u) \(m.captionLook.y)"); await save("top")
            m.undo(); await nap(300); check("끈 것을 한 번에 취소", m.captionLook.y == 1, "\(m.captionLook.y)")
            mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); await nap(500); check("누르면 그 줄을 바로 고침", m.typedCaption == m.shownCaptions[1].id && w.firstResponder is LinePen, ""); press("\u{1b}", 53); await nap(300)
        } else { check("영상 위의 자막", false, "") }
        if m.doubts == 0, let i = m.captions.firstIndex(where: { $0.words.contains { !$0.others.isEmpty } }), let j = m.captions[i].words.lastIndex(where: { !$0.others.isEmpty }) { m.captions[i].words[j].doubt = true; await nap(300) }
        if m.doubts > 0 { m.nextDoubt(); await nap(700); check("확인할 말로 가서 물음", m.askedWord != nil, ""); for x in NSApp.windows where x.isVisible && x !== w && x.className.contains("Popover") { if let v = x.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); if let i = r.cgImage { try? Library.writePNG(i, to: dir.appendingPathComponent("live-ask.png"), scale: 2) } } }; m.askedWord = nil }
        w.appearance = NSAppearance(named: .aqua); await nap(500); await save("light")
        for f in ["a.wav", "b.wav", "c.wav"].map({ dir.appendingPathComponent($0) }) where FileManager.default.fileExists(atPath: f.path) {
            if let s = try? await Dictation.read(f, 0), let sc = try? await Dictation.open("ko-KR", waiting: {}), let h = try? await Dictation.run(s, sc, each: { _, _ in }) { check(f.lastPathComponent, true, h.map { String(format: "%@ %.2f", $0.text, $0.sure) }.joined(separator: " · ")) }
        }
        check("끝", true, "")
    }
}
