@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 영상 위의 표시와 스크롤 따라가기.
@MainActor
enum SignTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static let size = CGSize(width: 1200, height: 750), head = 60.0, side = 260.0, count = 180
    /// 가릴 줄이 처음 놓인 자리(위에서 잰 화소).
    private static let secret = CGRect(x: 420, y: 380, width: 360, height: 30)
    /// 장면마다 스크롤된 만큼. 1초부터 내려가고, 창이 떴다 닫힌 뒤에 조금 더, 다시 올라온다.
    private static let path: [Double] = {
        var y = 0.0
        return (0..<count).map { i in
            let t = Double(i) / 30
            if t > 1, t <= 1.6 { y += 9.5 * sin((t - 1) / 0.6 * .pi) + 1 }
            if t > 3, t <= 3.5 { y += 13 }
            if t > 4, t <= 4.6 { y -= 21 }
            return y
        }
    }()
    private static func pops(_ t: Double) -> Bool { t > 2 && t <= 2.5 }

    /// 흐림은 칸의 경계가 보이지 않게 이어지고, 칸이 가진 색보다 많은 것을 드러내지 않는다.
    static func haze(_ check: (String, Bool, String) -> Void) {
        let space = ZoomPainter.film, bars: (Int, Int) -> (UInt8, UInt8, UInt8) = { x, _ in x % 4 < 2 ? (250, 250, 250) : (20, 20, 20) }
        func row(_ i: CGImage) -> [Int] { (0..<i.width).map { Int(EditorTest.pixel(i, $0, i.height / 2)[0]) } }
        guard let hard = Blocks.make(12, 4, space, bars), let soft = Blocks.make(12, 4, space, soft: true, bars), let even = Blocks.make(5, 1, space, soft: true, { _, _ in (90, 140, 200) }) else { check("흐린 그림 만들기", false, ""); return }
        let r: [Int] = row(soft)
        var bend = 0; for i in 1..<(r.count - 1) { let side: Int = r[i - 1] + r[i + 1]; bend = max(bend, abs(side - 2 * r[i])) }
        check("모자이크는 칸 그대로", hard.width == 12 && hard.height == 4, "\(hard.width)")
        check("흐림에 칸의 경계가 보이지 않음", r.count == 96 && bend <= 6, "\(r.count) \(bend)")
        // 읽을 때 색 공간을 바꾸며 1쯤 어긋나므로 같은 색의 모자이크와 견준다.
        let plain = row(hard), low = plain.min()!, high = plain.max()!
        check("흐림이 칸의 색을 넘지 않음", r.min()! >= low && r.max()! <= high && r.max()! - r.min()! > 100, "\(r.min()!)~\(r.max()!) 칸 \(low)~\(high)")
        let same = Blocks.make(5, 1, space) { _, _ in (90, 140, 200) }.map { EditorTest.pixel($0, 2, 0) } ?? []
        check("한 가지 색은 흐려도 그 색", !same.isEmpty && (0..<even.width).allSatisfy { EditorTest.pixel(even, $0, 1) == same }, "\(same)")
        // 확대해서 가림막이 화면 밖으로 이어질 때 화면 끝이 어두워지지 않는다.
        let card = CGSize(width: 600, height: 400), veil = Sign(kind: .veil, start: 0, end: 1, ax: 0, ay: 0.2, bx: 1, by: 0.8, at: 0.5)
        var look = veil.look; look.cover = .blur
        if let film = SignFilm([.init(sign: veil, ride: .still, from: 0, to: 1)], reel: Reel(duration: 1), card: card, source: card, space: space) {
            let sight = SignSight(id: veil.id, kind: .veil, look: look, a: CGPoint(x: -500, y: 80), b: CGPoint(x: 900, y: 320), alpha: 1, grown: 1, part: CGRect(x: 0, y: 0.2, width: 1, height: 0.6), word: nil)
            let white = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: card)), out = CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(film.lay([sight], over: white), from: CGRect(origin: .zero, size: card))
            let ends = out.map { i in [1, 300, 598].map { Int(EditorTest.pixel(i, $0, 200)[0]) } } ?? []
            check("화면 밖으로 이어져도 끝이 어두워지지 않음", ends.count == 3 && ends.allSatisfy { $0 > 245 }, "\(ends)")
        } else { check("가림막 그리기", false, "") }
        let t0 = CACurrentMediaTime(); for _ in 0..<10 { _ = Blocks.make(200, 200, space, soft: true, bars) }; print("INFO 가장 큰 흐림 한 장 \(Int((CACurrentMediaTime() - t0) * 100))ms")
    }

    /// 머리글과 옆 막대는 가만히 있고 가운데 글만 스크롤되는 화면. 가릴 줄은 자홍색 줄무늬다.
    /// lag만큼 늦게 나오는 장면으로 만들면, 따로 찍은 화면이 어긋난 것과 같다.
    private static func film(_ url: URL, lag: Int = 0) async throws {
        let w = Int(size.width), h = Int(size.height), long = 2400.0, wide = size.width - side
        guard let page = Renderer.bitmap(Int(wide), Int(long)), let writer = try? MovieWriter(url: url, width: w, height: h, fps: 30, tracks: []) else { throw CaptureError("점검용 영상을 만들지 못했습니다.") }
        func text(_ c: CGContext, _ s: String, _ x: Double, _ y: Double, _ z: Double) {
            c.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: z), .foregroundColor: NSColor.black])), c)
        }
        page.setFillColor(CGColor(gray: 1, alpha: 1)); page.fill(CGRect(x: 0, y: 0, width: wide, height: long))
        for i in 0..<48 {
            text(page, "주문 \(i * 379 % 9973)  \(["하늘", "도윤", "서아"][i % 3])  \(i * 7919 % 100_000)원  배송 \(i % 5)", 40, long - Double(i) * 50 - 34, 19)
            if i % 6 == 0 { page.setFillColor(CGColor(gray: 0.8, alpha: 1)); page.fill(CGRect(x: 700, y: long - Double(i) * 50 - 44, width: 160, height: 32)) }
        }
        page.setFillColor(CGColor(gray: 1, alpha: 1)); page.fill(CGRect(x: secret.minX - side - 10, y: long - (secret.maxY - head) - 8, width: secret.width + 20, height: secret.height + 16))
        for x in stride(from: 0.0, to: secret.width, by: 12) { page.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)); page.fill(CGRect(x: secret.minX - side + x, y: long - (secret.maxY - head), width: 6, height: secret.height)) }
        let sheet = page.makeImage()!
        for n in 0..<count {
            let i = min(count - 1, max(0, n - lag))
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(CGColor(gray: 0.94, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
            c.saveGState(); c.clip(to: CGRect(x: side, y: 0, width: wide, height: size.height - head)); c.draw(sheet, in: CGRect(x: side, y: size.height - head - long + path[i], width: wide, height: long)); c.restoreGState()
            for k in 0..<9 { text(c, "메뉴 \(k + 1)", 34, size.height - head - 50 - Double(k) * 46, 18) }
            c.setFillColor(CGColor(srgbRed: 0.2, green: 0.32, blue: 0.62, alpha: 1)); c.fill(CGRect(x: 0, y: size.height - head, width: size.width, height: head))
            if pops(Double(i) / 30) { c.setFillColor(CGColor(gray: 0, alpha: 0.5)); c.fill(CGRect(origin: .zero, size: size)); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 380, y: 220, width: 440, height: 300)); text(c, "정말 지울까요?", 480, 380, 30) }
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: Int64(n), timescale: 30))
        }
        try await writer.finish(at: CMTime(value: Int64(count), timescale: 30))
    }
    /// 그림에서 자홍색 화소의 수.
    nonisolated private static func pink(_ i: CGImage) -> Int {
        guard let c = Renderer.bitmap(i.width, i.height) else { return -1 }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
        var n = 0
        for y in 0..<i.height { for x in 0..<i.width { let q = y * c.bytesPerRow + x * 4, a = Int(p[q]), g = Int(p[q + 1]), b = Int(p[q + 2]); if a > 170, b > 170, g < 120 { n += 1 } } }
        return n
    }
    private static func frames(_ url: URL, _ step: Double, _ end: Double) async throws -> [(t: Double, image: CGImage)] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        var out: [(Double, CGImage)] = []
        for t in stride(from: 0.01, to: end, by: step) { out.append((t, try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)) }
        return out
    }
    private static func sign(_ k: Sign.Kind, _ a: Double, _ b: Double, _ r: CGRect, at: Double = 0, _ look: Sign.Look = .init()) -> Sign {
        Sign(kind: k, start: a, end: b, ax: r.minX / size.width, ay: r.minY / size.height, bx: r.maxX / size.width, by: r.maxY / size.height, at: at, look: look)
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults, kept = MovieModel.keptSign; MovieModel.defaults = nil; MovieModel.keptSign = .init()
        RawStore.folder = dir.appendingPathComponent("sign-originals", isDirectory: true)
        defer { RawStore.folder = was; MovieModel.defaults = defaults; MovieModel.keptSign = kept }
        sums(check); haze(check)
        let url = dir.appendingPathComponent("sign.mov"); try? FileManager.default.removeItem(at: url)
        do {
            try await film(url); await follow(url, check); try await save(url, dir, check); await window(url, dir, check)
        } catch { check("표시", false, "\(error)") }
    }

    /// 자르고 이어 붙이는 것은 따로 돌린다.
    static func cuts(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = (Ties.folder, RawStore.folder, Joined.folder), defaults = MovieModel.defaults, kept = MovieModel.keptSign, work = dir.appendingPathComponent("sign-cuts-\(getpid())", isDirectory: true)
        MovieModel.defaults = nil; MovieModel.keptSign = .init(); try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        (Ties.folder, RawStore.folder, Joined.folder) = (work.appendingPathComponent("ties"), work.appendingPathComponent("raw"), work.appendingPathComponent("joined"))
        defer { (Ties.folder, RawStore.folder, Joined.folder) = was; MovieModel.defaults = defaults; MovieModel.keptSign = kept; try? FileManager.default.removeItem(at: work) }
        let url = work.appendingPathComponent("sign.mov")
        do { try await film(url); try await cut(url, work, check) } catch { check("표시 자르기", false, "\(error)") }
    }

    private static func sums(_ check: (String, Bool, String) -> Void) {
        let r = CGRect(x: 300, y: 300, width: 200, height: 100), all = [sign(.box, 0, 2, r), sign(.arrow, 1, 3, r), sign(.veil, 0, 10, r), sign(.spot, 2, 4, r)], rows = Sign.rows(all)
        check("겹치는 표시만 아래 줄로", rows[all[0].id] == 0 && rows[all[1].id] == 1 && rows[all[3].id] == 0 && rows[all[2].id] == 2, "\(all.map { rows[$0.id] ?? -1 })")
        check("끄는 표시는 제 줄에", Sign.rows(all, held: (all[1].id, 0))[all[1].id] == 0, "")
        var bad = [sign(.box, 0, 2, r), sign(.box, 5, 4, r), sign(.box, 0, 99, r), sign(.box, 0, 2, CGRect(x: 3, y: 3, width: 1, height: 1)), sign(.box, 0, 2, r)]
        bad[4].ax = .nan; check("깨진 표시는 버림", Sign.checked(bad, 10).map(\.id) == [bad[0].id], "\(Sign.checked(bad, 10).count)")
        var odd = sign(.box, 0, 2, r); odd.look.ink = 77; odd.look.width = -4; odd.look.dim = 9; let l = Sign.checked([odd], 10)[0].look
        check("값이 벗어나면 바로잡음", l.ink == 5 && l.width == 0 && l.dim == 0.85, "\(l)")
        // 아래로 0.1씩 두 번 움직인 뒤 화면이 바뀌었다가 돌아온다.
        let pane = CGRect(x: 0.2, y: 0.1, width: 0.8, height: 0.9), steps: [Glide.Step] = [.init(t: 1, kind: .move, dy: -0.1, rect: pane), .init(t: 2, kind: .move, dy: -0.1, rect: pane), .init(t: 3, kind: .cut, rect: .unit), .init(t: 4, kind: .back, rect: .unit, from: 3), .init(t: 5, kind: .move, dy: 0.05, rect: pane)]
        let p = CGPoint(x: 0.5, y: 0.5), a = Ride(steps, at: 0, p: p), b = Ride(steps, at: 6, p: p)
        func near(_ x: Double, _ y: Double) -> Bool { abs(x - y) < 1e-9 }
        let fore = [0.5, 1, 2.5, 4.5, 6].map { a.at($0).y }, due = [0, -0.1, -0.2, -0.2, -0.15]
        check("내용을 따라 움직임", zip(fore, due).allSatisfy { near($0, $1) } && a.at(3.5).lost, "\(fore)")
        let back = [6, 4.5, 2.5, 1.5, 0].map { b.at($0).y }, want = [0, -0.05, -0.05, 0.05, 0.15]
        let order = zip(back, want).allSatisfy { near($0, $1) }, missed = b.at(3.5).lost
        check("나중에 놓아도 앞을 거슬러 따라감", order && missed, "\(back)")
        let fixed = [CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.5, y: 0.04)].map { Ride(steps, at: 0, p: $0).at(2.5).y }
        check("움직이지 않는 곳의 표시는 그대로", fixed == [0, 0], "\(fixed)")
        let one: [ClosedRange<Double>] = a.lost(0, 10), two: [ClosedRange<Double>] = a.lost(3.5, 3.7)
        check("따라가지 못한 동안을 앎", one == [3.0...4.0] && two == [3.5...3.7] && a.lost(4, 10).isEmpty, "\(one)")
        var g = Glide(); g.add(0...2, Array(steps[..<2])); g.add(4...6, Array(steps[4...])); let gaps = g.gaps(1, 7); g.add(2...4, Array(steps[2..<4]))
        let left: [ClosedRange<Double>] = [2.0...4.0, 6.0...7.0], none = g.gaps(0, 6).isEmpty
        check("본 곳은 다시 보지 않음", gaps == left && none && g.steps == steps && g.seen == [0.0...6.0], "\(gaps) \(g.seen)")
        // 이어 붙이느라 나뉘어도 가림막은 모두 덮는다.
        var w = MovieNote.Work(); w.signs = [sign(.veil, 0, 10, r), sign(.arrow, 1, 5, r)]; w.move(Shift([(0, 4, 0), (4, 10, 7)]), from: Stock(own: 10))
        let v = w.signs!.filter { $0.kind == .veil }, o = w.signs!.filter { $0.kind == .arrow }
        check("영상이 나뉘면 가림막도 나뉘어 덮음", v.map(\.start) == [0, 7] && v.map(\.end) == [4, 13] && Set(v.map(\.id)).count == 2 && o.map(\.start) == [1] && o.map(\.end) == [4], "\(v.map { [$0.start, $0.end] }) \(o.map { [$0.start, $0.end] })")
        let card = CGSize(width: 1200, height: 750)
        for (n, d) in [(300.0, "긴"), (24.0, "짧은")] {
            let s = SignSight(id: UUID(), kind: .arrow, look: .init(), a: CGPoint(x: 100, y: 100), b: CGPoint(x: 100 + n, y: 100), alpha: 1, grown: 1, part: .unit), b = SignArt.ink(s, card)?.path.boundingBoxOfPath ?? .null
            check("\(d) 화살표의 끝이 가리킨 곳에", abs(b.maxX - (100 + n)) < 6 && b.minX > 99 && b.height < b.width, "\(b)")
        }
        let whole = SignArt.grid(CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.04), card); check("가린 글자를 되짚을 수 없게 칸이 큼", whole.y <= 3 && whole.x < 30, "\(whole)")
    }

    private static func follow(_ url: URL, _ check: (String, Bool, String) -> Void) async {
        // 여섯 줄마다 비슷한 표를 빠르게 넘긴다. 줄을 건너뛰어 다른 줄과 맞추면 안 된다.
        var list = GlideWatch(), gone = 0; let rows = 900, tall = 60, moves = [0, 0, 60, 60, 340, 210, 190, 170, 90, -30, -200, -320, -260, -150, 0]
        let paper = (0..<9000).map { y -> [UInt8] in
            let n = y / tall, on = (20..<44).contains(y % tall)
            return (0..<GlideWatch.cols).map { x in !on || x % 8 > 5 ? 250 : x < 40 ? UInt8(90 + (n % 6) * 14 + x % 5 * 9) : UInt8(80 + (n * 37 + x * 11) % 97) }
        }
        for (i, d) in moves.enumerated() { gone += d; list.see(.init(h: rows, v: paper[(2000 + gone)..<(2000 + gone + rows)].flatMap { $0 }), Double(i) / 30) }
        let ran = list.steps.filter { $0.kind == .move }.map { Int(($0.dy * -Double(rows)).rounded()) }
        check("줄이 되풀이되는 표를 빨리 넘겨도 바로 셈", ran.count == 12 && zip(ran, moves.filter { $0 != 0 }).allSatisfy { abs($0 - $1) < 2 }, "\(ran)")
        guard let steps = await Glide.scan(url, 0...6) else { check("스크롤 읽기", false, ""); return }
        func off(_ at: Double) -> Double {
            let i0 = min(count - 1, Int(at * 30 + 0.01)), p = CGPoint(x: secret.midX / size.width, y: (secret.midY - path[i0]) / size.height), r = Ride(steps, at: at, p: p)
            var worst = 0.0
            for i in 0..<count where !pops(Double(i) / 30) { let y: Double = r.at(Double(i) / 30 + 0.001).y * Double(size.height); worst = max(worst, abs(y + path[i] - path[i0])) }
            return worst
        }
        check("스크롤을 화소 단위로 따라감", off(0) < 3 && off(3.8) < 3, String(format: "%.2f %.2f", off(0), off(3.8)))
        let kinds = steps.filter { $0.kind != .move }
        let popped = kinds.count == 2 && kinds[0].kind == .cut && kinds[1].kind == .back && abs(kinds[0].t - 2) < 0.1 && kinds[1].from == kinds[0].t
        check("창이 떴다 닫힌 것을 알아봄", popped, "\(kinds)")
        let still = [CGPoint(x: 0.08, y: 0.4), CGPoint(x: 0.5, y: 0.03)].map { Ride(steps, at: 0, p: $0) }
        let firm = still.allSatisfy { r in (0..<count).allSatisfy { i in r.at(Double(i) / 30 + 0.001).y == 0 } }
        check("옆 막대와 머리글은 움직이지 않은 것으로 봄", firm, "")
    }

    private static func save(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("영상 열기", false, ""); return }
        defer { m.close() }
        let near = secret.insetBy(dx: -8, dy: -6)
        m.edit { m.signs = [sign(.veil, 0, m.duration, near, .init(cover: .solid))] }
        let out = dir.appendingPathComponent("sign-out.mov"); try await m.render(to: out)
        // 살펴본 것이 다 끝난 뒤에 저장되고, 스크롤되는 동안에도 한 장면도 새지 않는다.
        let shown = try await FrameCount.all(out, 5.95, pink).filter { !pops($0.t) }, leak = shown.filter { $0.n > 0 }
        check("스크롤되는 동안에도 가린 것이 드러나지 않음", leak.isEmpty && shown.count > 150, "\(leak.prefix(6).map { String(format: "%.2f:%d", $0.t, $0.n) })")
        try? Library.writePNG(try await frames(out, 3, 3.1)[1].image, to: dir.appendingPathComponent("sign-solid.png"), scale: 1)
        m.pickedSign = m.signs[0].id; m.setRides(false); try await m.render(to: out)
        let loose = try await frames(out, 0.2, 5.9).filter { pink($0.image) > 50 }.count; check("따라가지 않게 하면 제자리에", loose > 3, "\(loose)"); m.undo()
        // 모자이크와 흐림은 줄무늬를 지운다.
        func stripes(_ i: CGImage) -> Int { let y = i.height - 1 - Int(secret.midY); return (0..<300).map { x -> Int in let a = EditorTest.pixel(i, Int(secret.minX) + 20 + x, y), b = EditorTest.pixel(i, Int(secret.minX) + 21 + x, y); return abs(Int(a[1]) - Int(b[1])) }.filter { $0 > 40 }.count }
        let raw = try await frames(url, 1, 0.5)[0].image
        for c in [Sign.Cover.mosaic, .blur] {
            m.setSign { $0.cover = c }; try await m.render(to: out); let i = try await frames(out, 1, 0.5)[0].image, p = EditorTest.pixel(i, Int(secret.midX), i.height - 1 - Int(secret.midY))
            check("\(c.name)으로 글자가 지워짐", stripes(raw) > 40 && stripes(i) < 20 && p[1] < 190 && p[0] > 200, "\(stripes(raw)) → \(stripes(i)) \(p)")
            try? Library.writePNG(i, to: dir.appendingPathComponent("sign-\(c.rawValue).png"), scale: 1)
        }
        // GIF, 확대, 자르기에서도 같은 곳을 덮는다.
        m.setSign { $0.cover = .solid }
        let gif = dir.appendingPathComponent("sign.gif")
        func gifLeaks() async throws -> Int { try await m.glided(); try await m.gifRecipe(10)(gif); guard let s = CGImageSourceCreateWithURL(gif as CFURL, nil) else { return -1 }; return (0..<CGImageSourceGetCount(s)).filter { !pops(Double($0) / 10 + 0.02) }.compactMap { CGImageSourceCreateImageAtIndex(s, $0, nil) }.filter { pink($0) > 0 }.count }
        let plain = try await gifLeaks(); check("GIF에서도 가려짐", plain == 0, "\(plain)")
        m.edit { m.zoomOn = true; m.zooms = [Zoom(start: 0.4, end: 5.6, scale: 1.8, stops: [.init(t: 0.4, x: 0.5, y: 0.45)])]; m.crop = CGRect(x: 0.1, y: 0.05, width: 0.85, height: 0.9) }
        try await m.render(to: out); let close = try await frames(out, 0.1, 5.9).filter { !pops($0.t - 0.001) }.filter { pink($0.image) > 0 }.count, tight = try await gifLeaks()
        check("확대하고 잘라도 가려짐", close == 0 && tight == 0, "\(close) \(tight)"); m.undo()
        // 네 가지를 함께 놓은 모습
        m.edit { m.signs = [sign(.veil, 0, 6, near), sign(.spot, 0, 6, CGRect(x: 300, y: 200, width: 640, height: 330)), sign(.box, 0, 6, CGRect(x: 960, y: 360, width: 170, height: 50)), sign(.arrow, 0, 6, CGRect(x: 520, y: 600, width: 60, height: -170), .init(ink: 0, width: 2))] }
        try await m.render(to: out); let four = try await frames(out, 1, 1.5); try? Library.writePNG(four[1].image, to: dir.appendingPathComponent("sign-four.png"), scale: 1)
        let px = { (x: Double, y: Double) in EditorTest.pixel(four[1].image, Int(x), four[1].image.height - 1 - Int(y)) }
        check("비춘 곳은 밝고 둘레는 어두움", px(700, 250)[0] > 235 && px(1180, 700)[0] < 130, "\(px(700, 250)) \(px(1180, 700))")
        check("상자가 제 색으로 그려짐", { $0[0] > 225 && $0[1] < 110 }(px(960, 385)), "\(px(960, 385))")
        // 적고 다시 열기
        let work = m.now; m.close(); let again = await MovieModel.load(url)
        check("다시 열어도 표시가 그대로", again?.signs == work.signs && again?.changed == true, "\(again?.signs.count ?? -1)")
        check("살펴본 스크롤은 다시 읽지 않음", again?.main.glide.gaps(0, 6).isEmpty == true && again?.gliding == nil, "")
        again?.edit { again?.signs = [] }; again?.close()
    }

    /// 자르고, 순서를 바꾸고, 이어 붙이고, 포인터를 고쳐도 가린 것이 드러나지 않는다.
    private static func cut(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let out = dir.appendingPathComponent("sign-cut.mov"), near = secret.insetBy(dx: -8, dy: -6)
        guard let m = await MovieModel.load(url) else { check("자를 영상 열기", false, ""); return }
        m.edit { m.signs = [sign(.veil, 0, m.duration, near, .init(cover: .solid))]; m.reel.split(2.7) }
        // 떴다 닫히는 창에 덮인 동안은 뺀다. slow는 완성본의 때를 원본의 때로 바꾼다.
        func leaks(_ end: Double, least: Int? = nil, _ back: (Double) -> Double) async throws -> [String] {
            let all = try await FrameCount.all(out, end, pink); guard all.count >= least ?? Int(end * 28) else { return ["장면 \(all.count)"] }
            return all.filter { $0.n > 0 && !pops(back($0.t)) }.map { String(format: "%.2f:%d", $0.t, $0.n) }
        }
        m.moveClip(1, to: 0); try await m.render(to: out); let a = try await leaks(5.9) { $0 < 3.3 ? $0 + 2.7 : $0 - 3.3 }
        check("스크롤된 뒤를 앞으로 옮겨도 가려짐", a.isEmpty && m.stock.all.count == 2, "\(a.prefix(8))")
        m.removeClip(m.reel.clips[1].id); try await m.render(to: out); let b = try await leaks(3.2) { $0 + 2.7 }
        check("자리를 정한 장면을 빼도 가려짐", b.isEmpty && abs(m.trim.length - 3.3) < 0.05, "\(b.prefix(8)) \(m.trim.length)")
        m.undo(); m.undo()
        // 짧은 가림막은 빨리 감아 더 짧아져도 남는다.
        m.edit { m.signs = [sign(.veil, 0, 0.6, near, .init(cover: .solid)), sign(.box, 0, 0.6, near)]; m.reel.setRate(m.reel.clips[0].id, 4) }
        try await m.render(to: out); let quick = try await leaks(0.13) { $0 * 4 }; check("빨리 감아 짧아진 가림막도 남음", m.signItems.map(\.sign.kind) == [.veil] && quick.isEmpty, "\(m.signItems.count) \(quick)")
        // 같은 영상을 다시 쓰므로 편집을 남기지 않는다.
        while m.canUndo { m.undo() }; check("처음대로 되돌림", m.reel.isWhole && m.stock.isPlain, ""); m.close()

        // 모양이 다른 영상 뒤에 잇고 화면을 채운다.
        let tall = dir.appendingPathComponent("sign-tall.mov"); try? FileManager.default.removeItem(at: tall); try await ZoomTest.movie(tall, 900, 750)
        guard let j = await MovieModel.load(tall) else { check("이을 영상 열기", false, ""); return }
        let base = j.duration; j.join([url]); await j.joinWork?.value
        let seat = Piece.seat(size, in: j.size, fills: false); func put(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: seat.minX + x / size.width * seat.width, y: seat.minY + y / size.height * seat.height) }
        var v = sign(.veil, 0, j.duration, near, at: base + 0.1, .init(cover: .solid)); v.put(put(near.minX, near.minY), put(near.maxX, near.maxY)); j.edit { j.signs = [v] }
        try await j.render(to: out); let fit = try await leaks(j.duration - 0.1, least: 170) { $0 - base }
        j.setFills(1, true); try await j.render(to: out); let full = try await leaks(j.duration - 0.1, least: 170) { $0 - base }
        check("화면을 채워도 가려짐", fit.isEmpty && full.isEmpty && j.stock.all.count == 2 && j.signs[0].rect.width > v.rect.width * 1.2, "\(fit.prefix(8)) \(full.prefix(8))")
        // 나눈 한쪽만 바꾸면 그쪽의 가림막만 옮겨진다.
        j.edit { j.reel.split(base + 2.7) }; j.moveClip(2, to: 0); j.setFills(0, false); try await j.render(to: out)
        let part = try await leaks(j.duration - 0.1, least: 170) { $0 < 3.3 ? $0 + 2.7 : $0 - 3.3 - base }
        check("한쪽만 바꿔도 양쪽 모두 가려짐", part.isEmpty && j.signs.count > 1 && j.stock.all.count == 3, "\(part.prefix(8)) \(j.signs.count)")
        // 자리를 정한 장면이 든 조각을 통째로 빼도, 그 장면에서부터 센다.
        let home = j.reel.clips.last!.id; j.removeClip(home); try await j.render(to: out)
        let gone = try await leaks(j.duration - 0.1, least: 95) { $0 + 2.7 }, kept = try? JSONDecoder().decode(MovieNote.Work.self, from: JSONEncoder().encode(j.now))
        check("이어 붙인 조각을 빼도 가려짐", gone.isEmpty && j.stock.all.count == 2 && j.signs.allSatisfy { $0.root.map { abs($0.t - 0.1) < 1e-6 } == true } && kept?.signs == j.signs, "\(gone.prefix(8)) \(j.signs.map(\.root))"); j.undo()
        j.undo(); j.undo(); j.undo(); j.undo(); check("되돌리면 가림막도 되돌아감", j.signs == [v], "\(j.signs.count)"); j.edit { j.signs = [] }; j.close()

        // 포인터 없는 화면은 따로 찍어 한 장면씩 어긋나 있다.
        for lag in [1, -1] {
            let film = dir.appendingPathComponent("sign-lag\(lag).mov"); try? FileManager.default.removeItem(at: film); try FileManager.default.copyItem(at: url, to: film)
            let raw = try RawStore.make(); try await Self.film(raw.screen, lag: lag); try RawStore.seal(raw, PointerShowTest.track(arrow: true), to: film)
            guard let p = await MovieModel.load(film) else { check("포인터가 있는 영상", false, ""); return }
            p.edit { p.signs = [sign(.veil, 0, p.duration, near, .init(cover: .solid))] }; p.changeLook { $0.size = 2 }
            try await p.render(to: out); let bad = try await leaks(5.9, least: 140) { $0 - Double(lag) / 30 }
            check("따로 찍은 화면이 \(lag > 0 ? "늦어도" : "일러도") 가려짐", p.pointerFilm != nil && p.reel.isWhole && bad.isEmpty, "\(p.pointerFilm != nil) \(bad.prefix(8))"); p.edit { p.signs = [] }; p.close()
        }
    }

    private static func window(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        guard let m = await MovieModel.load(url) else { check("표시 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close(); m.close() }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("sign-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags = []) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func key(_ c: String, _ code: UInt16) async { _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(350) }
        await nap(700)
        guard let s = find(host, MovieStage.Screen.self) else { check("영상 자리", false, ""); return }
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { s.tick(); await nap(16) } }
        func at(_ x: Double, _ y: Double) -> CGPoint { let r = s.room; return s.convert(CGPoint(x: r.minX + x * r.width, y: r.maxY - y * r.height), to: nil) }
        func drag(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = []) async { mouse(.leftMouseDown, a, f); for i in 1...8 { mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8), f); await run(16) }; mouse(.leftMouseUp, b, f); await run(120) }
        func near(_ a: Double, _ b: Double, _ d: Double = 0.006) -> Bool { abs(a - b) < d }
        m.seek(0.5); await run(300)
        await key("d", 2); check("D로 표시 패널이 열림", m.side == .sign && m.lanes.contains(.sign), ""); await run(300); snap("idle")
        await drag(at(0.75, 0.75), at(0.5, 0.52)); let a = m.signs.first
        check("영상 위를 끌면 화살표가 들어감", m.signs.count == 1 && a?.kind == .arrow && near(a!.ax, 0.75) && near(a!.by, 0.52) && near(a!.start, 0.5) && near(a!.length, 2.5) && m.pickedSign == a?.id && !m.playing, "\(String(describing: a))"); snap("arrow")
        check("끈 것은 한 번에 되돌림", m.done.count == 1, "\(m.done.count)")
        await drag(at(0.5, 0.52), at(0.6, 0.4)); check("끝을 잡으면 끝만 옮겨짐", near(m.signs[0].bx, 0.6, 0.01) && near(m.signs[0].by, 0.4, 0.01) && near(m.signs[0].ax, 0.75), "\(m.signs[0])")
        await drag(at(0.675, 0.575), at(0.575, 0.575)); check("몸통을 잡으면 통째로", near(m.signs[0].bx, 0.5, 0.012) && near(m.signs[0].ax, 0.65, 0.012), "\(m.signs[0])")
        // 화살표와 상자는 테두리 선 없이 점만 나온다. 놓거나 되돌리거나 재생하면 점도 함께 사라져야 한다.
        let held = s.grips; m.pickedSign = nil; await run(100); let freed = s.grips
        m.pickedSign = m.signs[0].id; await run(100); let again = s.grips; m.removeSign(); await run(100); let gone = s.grips; m.undo()
        check("손잡이 점은 고른 동안에만", held == 2 && freed == 0 && again == 2 && gone == 0, "\(held) \(freed) \(again) \(gone)")
        m.setSign(.box); await run(100)
        await drag(at(0.3, 0.2), at(0.5, 0.3), .shift); let b = m.signs.first { $0.kind == .box }
        check("⇧를 누르면 정사각형", b != nil && abs(b!.rect.width * size.width - b!.rect.height * size.height) < 6, "\(String(describing: b?.rect))")
        await drag(at(Double(b?.rect.maxX ?? 0), Double(b?.rect.maxY ?? 0)), at(0.6, 0.45)); check("모서리로 크기를 바꿈", near(Double(m.pickedMark?.rect.maxX ?? 0), 0.6, 0.01) && near(Double(m.pickedMark?.rect.minX ?? 0), 0.3, 0.01), "\(String(describing: m.pickedMark?.rect))"); snap("box")
        let four = s.grips; m.togglePlay(); await run(150); let rolling = s.grips; m.stopPlaying(); m.seek(0.5); await run(200)
        check("재생하는 동안 손잡이가 숨음", four == 4 && rolling == 0 && s.grips == 4, "\(four) \(rolling) \(s.grips)")
        let n = m.signs.count; m.pickedSign = nil; m.setSign(.veil)
        mouse(.leftMouseDown, at(0.8, 0.9)); mouse(.leftMouseUp, at(0.8, 0.9)); await run(150); check("그냥 누르면 표시가 생기지 않고 재생됨", m.signs.count == n && m.playing, ""); m.stopPlaying(); await run(200)
        m.seek(0.5); await run(300)
        await drag(at(secret.minX / size.width - 0.01, secret.minY / size.height - 0.01), at(secret.maxX / size.width + 0.01, secret.maxY / size.height + 0.01))
        check("가리기는 처음부터 끝까지", m.pickedMark?.kind == .veil && m.pickedMark?.start == 0 && near(m.pickedMark?.length ?? 0, m.duration), "\(String(describing: m.pickedMark))")
        for _ in 0..<SelfTest.patient(100) where m.gliding != nil { await run(50) }
        check("뒤에서 스크롤을 다 살펴봄", m.gliding == nil && !m.signLost(m.pickedMark!).isEmpty, "\(m.glideTurn)"); await run(300); snap("veil")
        check("겹친 표시는 줄이 나뉨", m.signTiers == 3, "\(m.signTiers)")
        // 가득 찼으면 끌어도 고른 표시가 바뀌지 않는다.
        let had = m.signs; m.edit { m.signs = had + (had.count..<Sign.most).map { _ in sign(.veil, 5, 6, CGRect(x: 20, y: 700, width: 30, height: 20)) } }
        let full = m.signs; await drag(at(0.1, 0.55), at(0.2, 0.62)); check("가득 차면 끌어도 고른 것이 그대로", m.signs == full && full.count == Sign.most && m.before == nil, "\(m.signs.count)")
        m.undo(); check("되돌리면 처음대로", m.signs == had, "\(m.signs.count)"); m.pickedSign = had.last { $0.kind == .veil }?.id; await run(100)
        // 스크롤된 뒤에 보이는 자리가 내용과 맞고, 그때 옮겨도 앞뒤가 이어진다.
        m.seek(1.9); await run(400); let v = m.pickedMark!, moved = m.signSpot(v).a.y - v.a.y
        check("스크롤된 만큼 따라가 있음", abs(moved * size.height + path[57]) < 3, "\(moved * size.height) \(path[57])"); snap("followed")
        m.placeSign(m.signSpot(v).a, m.signSpot(v).b); m.seek(0.5); await run(100); check("나중에 옮겨도 앞이 이어짐", abs(m.signSpot(m.pickedMark!).a.y - v.a.y) * size.height < 3, ""); m.undo()
        await run(100); m.pickedSign = m.signs.first { $0.kind == .veil }?.id
        // 시간 줄에서 다루기
        m.seek(0.5); m.pickedSign = m.signs.first { $0.kind == .box }?.id; let c = m.pickedMark!; m.edit { m.drag(c, .whole, by: 1) }; check("시간 줄에서 옮김", near(m.pickedMark!.start, c.start + 1) && near(m.pickedMark!.length, c.length), "")
        m.edit { m.drag(m.pickedMark!, .end, by: -9) }; check("길이는 가장 짧은 만큼까지", near(m.pickedMark!.length, Sign.shortest), "\(m.pickedMark!.length)"); m.undo(); m.undo()
        await key("\u{1b}", 53); check("Esc는 고른 것을 먼저 놓음", m.pickedSign == nil && m.side == .sign, "")
        m.pickedSign = m.signs.first { $0.kind == .box }?.id; let k = m.signs.count; await run(200); await key("\u{8}", 51); check("⌫로 지움", m.signs.count == k - 1 && !m.signs.contains { $0.kind == .box }, "\(m.signs.count)"); m.undo(); check("되돌리면 돌아옴", m.signs.count == k, "")
        m.insertSign(); check("단추로도 들어감", m.signs.count == k + 1 && m.pickedMark != nil, ""); m.undo()
        m.setSign(.spot); m.pickedSign = nil; m.seek(0.5); await run(100); await drag(at(0.28, 0.25), at(0.8, 0.7)); await run(300); snap("spot")
        m.setSign { $0.round = true }; m.setSign { $0.dim = 0.8 }; await run(200); check("다음에도 같은 모양", MovieModel.lastSign.round && MovieModel.lastSign.dim == 0.8, "")
        // 패널을 닫으면 넓은 상자의 안쪽은 재생을 막지 않는다.
        m.open(nil); m.dropPick(); await run(300); let mid = at(0.72, 0.62); mouse(.leftMouseDown, mid); mouse(.leftMouseUp, mid); await run(100); check("패널을 닫으면 안쪽을 눌러 재생", m.playing, ""); m.stopPlaying(); await run(200)
        m.seek(0.5); await run(200); m.toggleRoomy(); await run(400); snap("thin"); m.toggleRoomy()
        // 미리보기의 가림막은 재생기가 보여 주는 장면을 읽어 덮는다. 위는 머리글의 파랑, 아래는 흰 바탕이다.
        m.edit { m.signs = [sign(.veil, 0, 6, CGRect(x: 600, y: 10, width: 300, height: 100), .init(cover: .mosaic)), sign(.arrow, 0, 6, CGRect(x: 700, y: 200, width: 60, height: -140))] }; m.seek(0.6); await run(700); snap("mosaic")
        let shot = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: shot)
        func ink(_ x: Double, _ y: Double) -> [Int] { let p = at(x / size.width, y / size.height), k = CGFloat(shot.pixelsWide) / host.bounds.width, c = shot.colorAt(x: Int(p.x * k), y: Int((host.bounds.height - p.y) * k))?.usingColorSpace(.sRGB); return [c?.redComponent ?? 0, c?.greenComponent ?? 0, c?.blueComponent ?? 0].map { Int($0 * 255) } }
        let top = ink(860, 25), low = ink(860, 98), over = ink(717, 100)
        check("미리보기도 같은 자리를 칸으로 덮음", top[2] > top[0] + 60 && low.allSatisfy { $0 > 215 }, "\(top) \(low)")
        check("화살표는 가림막 위에", over[0] > 200 && over[1] < 130, "\(over)")
        w.appearance = NSAppearance(named: .aqua); m.open(.sign); await run(400); snap("light")
        m.edit { m.signs = [] }
    }
}
