@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 영상에서 개인정보를 찾아 가리기.
@MainActor
enum SecretTest {
    nonisolated private static let size = CGSize(width: 1200, height: 750), head = 60.0, count = 270
    private static let ink = NSColor(srgbRed: 0.85, green: 0, blue: 0.85, alpha: 1)
    nonisolated private static let names = ["haneul", "doyun", "seoa", "jiho", "minseo", "yuna"]
    nonisolated private static func mail(_ i: Int) -> String { "\(names[i % 6])\(i * 37 % 90 + 10)@\(["naver.com", "gmail.com", "moa.travel"][i % 3])" }
    nonisolated private static func call(_ i: Int) -> String { "010-\(i * 7919 % 9000 + 1000)-\(i * 5431 % 9000 + 1000)" }
    /// 스크롤된 만큼.
    nonisolated private static let path: [Double] = {
        var y = 0.0
        return (0..<count).map { i in
            let t = Double(i) / 30
            if t > 1, t <= 2.2 { y += 22 * sin((t - 1) / 1.2 * .pi) + 1 }
            if t > 3.5, t <= 4 { y -= 17 }
            return y
        }
    }()
    /// 비밀은 모두 자홍색이라, 저장한 영상에 그 색이 남았는지로 드러난 것을 안다.
    /// 목록을 스크롤하고, 창이 떴다 닫히고, 옆으로 넘어가고, 글자를 하나씩 치고, 포인터가 지나가고, 화면이 바뀐다.
    /// turned면 휴대폰을 세워 찍은 것처럼 눕혀 적고 돌리라는 표시를 단다.
    private static func film(_ url: URL, _ span: Range<Int> = 0..<count, turned: Bool = false) async throws {
        let w = Int(turned ? size.height : size.width), h = Int(turned ? size.width : size.height)
        guard let writer = try? MovieWriter(url: url, width: w, height: h, fps: 30, tracks: []) else { throw CaptureError("점검용 영상을 만들지 못했습니다.") }
        func text(_ c: CGContext, _ s: String, _ x: Double, _ top: Double, _ z: Double, _ color: NSColor = .black) {
            c.textPosition = CGPoint(x: x, y: size.height - top); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: z), .foregroundColor: color])), c)
        }
        for i in span {
            let t = Double(i) / 30
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            if turned { c.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)) }
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
            let slide = t < 4.5 ? 0 : t > 5 ? 1 : (t - 4.5) / 0.5, x = -slide * size.width
            if t < 7.5, slide < 1 {
                c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: size.width, height: size.height - head))
                for k in 0..<36 {
                    let y = head + 40 + Double(k) * 48 - path[i]; guard y > 20, y < size.height + 40 else { continue }
                    text(c, "주문 \(k * 379 % 9973)", x + 40, y, 18); text(c, mail(k), x + 260, y, 18, ink); text(c, call(k), x + 640, y, 18, ink); text(c, "\(k * 7919 % 100_000)원", x + 920, y, 18)
                }
                c.restoreGState()
            }
            if t < 7.5, slide > 0 {
                let x = x + size.width
                text(c, "결제 정보", x + 60, 150, 26); text(c, "4242 4242 4242 4242", x + 60, 220, 22, ink); text(c, "보내는 사람", x + 60, 300, 20); text(c, "help.desk@moa.travel", x + 240, 300, 20, ink); text(c, "SSN 확인", x + 60, 380, 20); text(c, "219-09-9999", x + 240, 380, 20, ink)
                // 다 칠 때까지는 비밀이 아니라 검은 글씨로 둔다. 다 친 뒤에는 자홍색이 된다.
                let typed = "new.member@gmail.com", n = max(0, min(typed.count, Int((t - 5.4) * 24)))
                text(c, "받는 사람", x + 60, 460, 20); if n > 0 { text(c, String(typed.prefix(n)), x + 240, 460, 20, n == typed.count ? ink : .black) }
            }
            c.setFillColor(CGColor(srgbRed: 0.2, green: 0.32, blue: 0.62, alpha: 1)); c.fill(CGRect(x: 0, y: size.height - head, width: size.width, height: head))
            if t > 2.6, t <= 3.1 { c.setFillColor(CGColor(gray: 0, alpha: 0.5)); c.fill(CGRect(origin: .zero, size: size)); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 330, y: 220, width: 540, height: 300)); text(c, "이 주소로 보낼까요?", 400, 330, 24); text(c, "owner77@moa.travel", 400, 400, 24, ink) }
            if t > 6.4, t <= 7.3 { c.setFillColor(CGColor(gray: 0, alpha: 1)); let q = (t - 6.4) / 0.9; c.fillEllipse(in: CGRect(x: 120 + q * 420, y: size.height - 312, width: 18, height: 26)) }
            if t >= 7.5 { text(c, "보냈습니다", 480, 360, 40) }
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: Int64(i - span.lowerBound), timescale: 30))
        }
        try await writer.finish(at: CMTime(value: Int64(span.count), timescale: 30))
        guard turned else { return }
        let movie = AVMutableMovie(url: url)
        for t in try await movie.loadTracks(withMediaType: .video) { t.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.width, ty: 0) }
        try movie.writeHeader(to: url, fileType: .mov, options: .addMovieHeaderToDestination)
    }
    /// 드러난 비밀의 화소 수. 창 뒤에서 어두워진 글씨도 읽을 수 있으므로 함께 센다.
    nonisolated private static func pink(_ i: CGImage) -> Int {
        guard let c = Renderer.bitmap(i.width, i.height) else { return -1 }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
        var n = 0
        for y in 0..<i.height { for x in 0..<i.width { let q = y * c.bytesPerRow + x * 4, g = Int(p[q + 1]); if Int(p[q]) - g > 45, Int(p[q + 2]) - g > 45 { n += 1 } } }
        return n
    }
    /// 드러난 화소가 있는 장면들과, 가장 많이 드러난 만큼.
    private static func bare(_ url: URL, _ step: Double, _ end: Double, dir: URL? = nil) async throws -> (bad: [String], most: Int) {
        var bad: [String] = [], most = 0
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true
        if step < 0.05 {
            let all = try await FrameCount.all(url, end, pink); guard all.count >= Int(end * 28) else { return (["장면 \(all.count)"], 0) }
            for (t, n) in all {
                most = max(most, n); guard n > 12 else { continue }
                bad.append(String(format: "%.2f:%d", t, n))
                if let dir, bad.count % 9 == 1, let i = try? await g.image(at: CMTime(seconds: t + 0.001, preferredTimescale: 600)).image { try? Library.writePNG(i, to: dir.appendingPathComponent(String(format: "bare-%.2f.png", t)), scale: 1) }
            }
            return (bad, most)
        }
        for t in stride(from: 0.01, to: end, by: step) {
            let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, n = pink(i); most = max(most, n)
            if n > 12 { bad.append(String(format: "%.2f:%d", t, n)); if let dir, bad.count % 9 == 1 { try? Library.writePNG(i, to: dir.appendingPathComponent(String(format: "bare-%.2f.png", t)), scale: 1) } }
        }
        return (bad, most)
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults, kept = MovieModel.keptSign; MovieModel.defaults = nil; MovieModel.keptSign = .init()
        RawStore.folder = dir.appendingPathComponent("secret-originals", isDirectory: true)
        defer { RawStore.folder = was; MovieModel.defaults = defaults; MovieModel.keptSign = kept }
        rules(check); sums(check); await hard(dir, check); await melts(dir, check); await melts(dir, { check("화면이 덜 가라앉아도 " + $0, $1, $2) }, settle: true); await flick(dir, check)
        let url = dir.appendingPathComponent("secret.mov"); try? FileManager.default.removeItem(at: url)
        do { try await film(url); try await window(url, dir, check) } catch { check("영상 개인정보", false, "\(error)") }
    }
    /// 여러 스레드에서 차례로 담는다.
    private final class Box<T>: @unchecked Sendable {
        private var all: [T] = [], next = 0; private let lock = NSLock()
        func add(_ v: T) -> Int { lock.withLock { all.append(v); return all.count - 1 } }
        func take() -> T? { lock.withLock { next < all.count ? { next += 1; return all[next - 1] }() : nil } }
        var items: [T] { lock.withLock { all } }
    }
    /// 글자 인식은 Mac마다, 때마다 조금씩 다르다. 몇 줄을 놓치고 상자가 흔들려도 드러나지 않아야 한다.
    /// 읽은 것을 한 번 담아 두고, 틀리는 모양만 바꿔 가며 되풀이한다.
    static func shaken(dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("secret-shaken.mov"), read = Box<[Privacy.Finding]>(), ink = Box<[CGPoint]>(), times0 = Box<Double>(); try? FileManager.default.removeItem(at: url)
        do {
            try await film(url)
            guard await SecretScan.run(url, 0...9, book: .init(), read: { let f = await Privacy.scan($0); _ = read.add(f); return f }, tell: { r in _ = times0.add(r.t) }) != nil else { check("흔들어 볼 영상", false, ""); return }
            let frames = try await FrameCount.all(url, 8.95) { i in ink.add(points(i)) }.map { (t: $0.0, at: ink.items[$0.1]) }
            check("드러날 글이 있는 장면", frames.filter { !$0.at.isEmpty }.count > 150, "\(frames.count)")
            // 46과 58은 같은 글이 두 줄에 있을 때 한 줄이 드러났던 것이다.
            let times = times0.items
            let all = read.items, frame = frames, seeds = ProcessInfo.processInfo.environment["PEEKO_SEED"].flatMap(Int.init).map { [$0] } ?? ProcessInfo.processInfo.environment["PEEKO_SEEDS"].flatMap(Int.init).map { k in (0...30).map { $0 + 31 * k } } ?? Array(0...30) + [46, 58]
            // 서로 상관없으므로 몇씩 함께 돌린다.
            let runs = await withTaskGroup(of: Shaken?.self) { g in
                var out: [Shaken] = [], next = 0
                func more() { if next < seeds.count { let n = seeds[next]; next += 1; g.addTask { await shake(url, n, all, times, frame, told: seeds.count == 1) } } }
                for _ in 0..<4 { more() }
                while let r = await g.next() { if let r { out.append(r) }; more() }
                return out.sorted { $0.seed < $1.seed }
            }
            let worst = runs.compactMap { r in r.bad.first.map { "\(r.seed)번 \(r.bad.count)장 \($0) \(r.bad.last!)" } }, odd = runs.flatMap(\.odd), few = runs.map(\.count).min() ?? 0, most = runs.map(\.count).max() ?? 0
            check("흔들어 본 것이 모두 끝남", runs.count == seeds.count, "\(runs.count)")
            check("인식이 놓치고 흔들려도 드러나지 않음", worst.isEmpty, "\(worst.count)가지 \(worst) \(reads(Dictionary(uniqueKeysWithValues: Set(all.joined().map(\.text)).sorted().enumerated().map { ($0.offset, $0.element) })))")
            // 잘못 읽은 글은 따로 세질 수도, 이어진 덕에 세지지 않을 수도 있다.
            check("인식이 흔들려도 수는 거의 같음", runs.allSatisfy { $0.count >= 53 && $0.count - $0.wrong <= 58 }, "\(few)~\(most) \(runs.filter { $0.count - $0.wrong > 58 || $0.count < 53 }.map { "\($0.seed)번" })")
            let twice = runs.flatMap(\.twice); check("훑어볼 그림에는 곳마다 한 번씩만", twice.isEmpty, "\(twice.count) \(twice.prefix(8))")
            check("훑어볼 장면의 곳은 그때 모두 덮여 있음", odd.isEmpty, "\(odd.prefix(8))")
        } catch { check("흔들어 볼 영상", false, "\(error)") }
    }
    /// 다른 Mac에서만 실패할 때 무엇을 다르게 읽었는지 알 수 있게 적는다. 점검 영상의 글은 모두 지어낸 것이다.
    private static func reads(_ names: [Int: String]) -> String { names.values.sorted().joined(separator: " | ") }
    /// 영상에 적은 적이 없는 글, 곧 잘못 읽은 것의 수.
    nonisolated private static func misread(_ names: some Collection<String>) -> Int {
        func bare(_ s: String) -> String { s.lowercased().filter { $0 != " " } }
        let real = Set(((0..<36).flatMap { [mail($0), call($0)] } + ["4242 4242 4242 4242", "help.desk@moa.travel", "219-09-9999", "new.member@gmail.com", "owner77@moa.travel"]).map(bare))
        return names.filter { !real.contains(bare($0)) }.count
    }
    private struct Shaken: Sendable { var seed: Int, count: Int, wrong: Int, bad: [String], odd: [String], twice: [String] }
    /// 읽은 것에서 몇을 빼고 상자를 흔들어 다시 찾고, 가림막 밖에 남은 비밀을 센다.
    nonisolated private static func shake(_ url: URL, _ seed: Int, _ read: [[Privacy.Finding]], _ times: [Double], _ frames: [(t: Double, at: [CGPoint])], told: Bool) async -> Shaken? {
        var n = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
        func dice() -> Double { n ^= n >> 12; n ^= n << 25; n ^= n >> 27; return Double((n &* 2_685_821_657_736_338_717) >> 11) / 9_007_199_254_740_992 }
        let miss = seed == 0 ? 0 : seed % 3 == 0 ? 0.25 : seed % 3 == 1 ? 0.05 : 0.12, faulty = Box<[Privacy.Finding]>(), slips = seed % 4 == 2
        // 한 번도 읽히지 않은 글은 알 길이 없다. 그 자리에서 한 번은 읽히고, 세 번 잇달아 놓치지는 않는다.
        // 같은 글을 때마다 다르게 읽는 Mac이 있어, 글이 아니라 목록의 몇 번째 줄인지로 센다.
        func key(_ f: Privacy.Finding, _ t: Double) -> String {
            let side = Int(f.rect.minX / 300)
            guard t < 4.5, !(2.6...3.1).contains(t) else { return "\(t < 4.5 ? "창" : "뒤") \(Int(f.rect.midY / 20)) \(side)" }
            // 창이 떴다 닫히면 이어지지 않으므로 앞뒤를 따로 센다.
            return "\(t < 2.6 ? "앞줄" : "줄") \(Int(((size.height - f.rect.midY + 6 - head - 40 + path[min(path.count - 1, Int((t * 30).rounded()))]) / 48).rounded())) \(side)"
        }
        // 글자를 잘못 읽거나 앞을 놓치고 읽는 것도 섞는다.
        func slip(_ s: String) -> String { guard slips, dice() < 0.15, s.count > 8 else { return s }; var c = Array(s); let i = Int(dice() * 6); if dice() < 0.3, s.contains("@") { return String(c.dropFirst(i + 1)) }; c[i] = c[i] == "7" ? "1" : "7"; return String(c) }
        var left: [String: Int] = [:], row: [String: Int] = [:]; for (n, all) in read.enumerated() { for f in all { left[key(f, times[n]), default: 0] += 1 } }
        for (n, all) in read.enumerated() {
            let kept = all.filter { f in let k = key(f, times[n]); if dice() >= miss || left[k]! < 2 || row[k, default: 0] > 1 { row[k] = 0; return true }; left[k]! -= 1; row[k, default: 0] += 1; return false }
            _ = faulty.add(seed == 0 ? kept : kept.map { var f = $0; f.text = slip(f.text); f.rect = f.rect.offsetBy(dx: (dice() - 0.5) * 4, dy: (dice() - 0.5) * f.rect.height * 0.2); return f })
        }
        guard let r = await SecretScan.run(url, 0...9, book: .init(), read: { _ in faulty.take() ?? [] }) else { return nil }
        let s = r.found
        let bad = frames.compactMap { f -> String? in
            let over = s.spots.filter { $0.start <= f.t && $0.end > f.t }.map { k in (k.rides ? SecretTrail.move(k.rect, r.steps, from: k.at, to: f.t).0 : k.rect).insetBy(dx: -0.001, dy: -0.001) }
            let left = f.at.filter { p in !over.contains { $0.contains(p) } }
            return left.count > 12 ? String(format: "%.2f:%d(%.2f,%.2f)", f.t, left.count, left.map(\.x).min()!, left.map(\.y).min()!) : nil
        }
        if told {
            for (k, n) in Dictionary(grouping: read.enumerated().flatMap { n, all in all.map { (key($0, times[n]), times[n]) } }, by: \.0).sorted(by: { $0.key < $1.key }) { print("LINE", k, n.map(\.1)) }
            for v in r.steps where v.kind != .move { print("STEP", v.t, v.kind, v.rect) }
            for (n, all) in faulty.items.enumerated() { print("READ", n, times[n], "뺌", read[n].filter { f in !all.contains { $0.text == f.text } }.map { "\($0.text) \($0.rect.minY)" }) }
            for k in s.spots { print("SPOT", r.book.names[k.word] ?? "-", k.start, k.end, k.at, k.y, k.rides, "x", k.x, k.w) }
        }
        let odd = s.shots.filter { v in !v.places.isSubset(of: Set(s.spots.filter { $0.rides && $0.start <= v.t && $0.end > v.t }.map(\.place))) }.map { "\(seed)번 \($0.t)" }
        // 잘못 읽은 글은 같은 자리에 겹쳐 놓이므로 그만큼은 더 있을 수 있다.
        let wrong = Self.misread(r.book.names.values), twice = s.shots.filter { v in !(0...wrong).contains(s.here(v).count { $0.place >= 0 } - v.places.count) }.map { v in "\(seed)번 \(v.t) \(s.here(v).count { $0.place >= 0 })/\(v.places.count)" }
        return Shaken(seed: seed, count: s.count, wrong: Self.misread(r.book.names.values), bad: bad, odd: odd, twice: twice)
    }
    /// 비밀의 색이 있는 자리(0~1). 가로세로 하나씩 건너 본다.
    nonisolated private static func points(_ i: CGImage) -> [CGPoint] {
        guard let c = Renderer.bitmap(i.width, i.height) else { return [] }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        var out: [CGPoint] = []
        for y in stride(from: 0, to: i.height, by: 2) { for x in stride(from: 0, to: i.width, by: 2) { let q = y * c.bytesPerRow + x * 4, g = Int(p[q + 1]); if Int(p[q]) - g > 45, Int(p[q + 2]) - g > 45 { out.append(CGPoint(x: (Double(x) + 0.5) / Double(i.width), y: (Double(y) + 0.5) / Double(i.height))) } } }
        return out
    }
    /// 이어 붙이고 돌려 찍은 것은 따로 돌린다.
    static func mixes(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = (Ties.folder, RawStore.folder, Joined.folder), defaults = MovieModel.defaults, kept = MovieModel.keptSign, work = dir.appendingPathComponent("secret-mixes-\(getpid())", isDirectory: true)
        MovieModel.defaults = nil; MovieModel.keptSign = .init(); try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        (Ties.folder, RawStore.folder, Joined.folder) = (work.appendingPathComponent("ties"), work.appendingPathComponent("raw"), work.appendingPathComponent("joined"))
        defer { (Ties.folder, RawStore.folder, Joined.folder) = was; MovieModel.defaults = defaults; MovieModel.keptSign = kept; try? FileManager.default.removeItem(at: work) }
        let url = work.appendingPathComponent("secret.mov")
        do { try await film(url); try await others(url, work, check) } catch { check("이어 붙인 영상의 개인정보", false, "\(error)") }
    }

    /// 화면이 잇달아 바뀌던 끝에 한 장만 거쳐 옆으로 넘어간다. 그 한 장에서 밀려나 있는 글도 가려져야 한다.
    private static func flick(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("secret-flick.mov"), W = 1120, H = 700; try? FileManager.default.removeItem(at: url)
        func page(_ tone: CGFloat, _ words: String, _ bar: CGFloat) -> CGImage? {
            guard let c = Renderer.bitmap(W, H) else { return nil }
            c.setFillColor(CGColor(gray: tone, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H)); c.setFillColor(CGColor(gray: bar, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: 420))
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.black])); c.textPosition = CGPoint(x: 600, y: 560); CTLineDraw(l, c)
            return c.makeImage()
        }
        do {
            guard let writer = try? MovieWriter(url: url, width: W, height: H, fps: 30, tracks: []), let a = page(0.95, "seoyun@example.com", 0.8), let b = page(0.95, "seoyun@example.com", 0.5), let next = page(0.7, "오늘의 날씨", 0.9) else { check("한 장만 거쳐 넘어가는 화면", false, ""); return }
            let all = CGRect(x: 0, y: 0, width: W, height: H), mid = 33, shift = 300
            for i in 0..<75 {
                guard let g = Renderer.bitmap(W, H) else { continue }; var p: CVPixelBuffer?
                g.draw(i < 30 ? a : i <= mid ? b : next, in: all.offsetBy(dx: i == mid ? -CGFloat(shift) : 0, dy: 0)); if i == mid { g.draw(next, in: all.offsetBy(dx: CGFloat(W - shift), dy: 0)) }
                CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &p); CVPixelBufferLockBaseAddress(p!, [])
                let o = CGContext(data: CVPixelBufferGetBaseAddress(p!), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                o.draw(g.makeImage()!, in: all); CVPixelBufferUnlockBaseAddress(p!, []); try await writer.add(p!, at: CMTime(value: Int64(i), timescale: 30))
            }
            try await writer.finish(at: CMTime(value: 75, timescale: 30))
            guard let r = await SecretScan.run(url, 0...2.5, book: .init()) else { check("한 장만 거쳐 넘어가는 화면", false, "읽지 못함"); return }
            let t = Double(mid) / 30, at = CGRect(x: 605.0 / Double(W) - Double(shift) / Double(W), y: 1 - 575.0 / Double(H), width: 0.1, height: 0.02)
            let over = r.found.spots.filter { $0.start <= t && $0.end > t + 0.01 }.map(\.rect)
            check("넘어가는 한 장에서 밀린 글도 가림", over.contains { $0.contains(at) }, "\(over) 단계 \(r.steps.map { ($0.t, $0.kind) }) 전체 \(r.found.spots.map { ($0.start, $0.end, $0.w) })")
        } catch { check("한 장만 거쳐 넘어가는 화면", false, "\(error)") }
    }
    /// 얼룩진 어두운 바탕에 뜬 창이 제자리에서 서서히 사라진다. 창이 사라진 뒤에는 아무것도 가리지 않아야 한다.
    /// settle이면 거칠게 압축한 영상처럼, 다 사라진 뒤에도 구석이 한동안 조금씩 달라진다.
    private static func melts(_ dir: URL, _ check: (String, Bool, String) -> Void, settle: Bool = false) async {
        let url = dir.appendingPathComponent("secret-melt.mov"), W = 1120, H = 700, out = 1.5, end = 1.75; try? FileManager.default.removeItem(at: url)
        do {
            guard let writer = try? MovieWriter(url: url, width: W, height: H, fps: 60, tracks: []), let back = Renderer.bitmap(W, H), let card = Renderer.bitmap(W, H) else { check("사라지는 창", false, ""); return }
            for x in 0..<56 { for y in 0..<35 { let g = 0.07 + 0.05 * sin(Double(x) * 0.21) * cos(Double(y) * 0.17) + 0.006 * Double((x * 7 + y * 13) % 5); back.setFillColor(CGColor(srgbRed: g, green: g * 1.1, blue: g * 1.5, alpha: 1)); back.fill(CGRect(x: x * 20, y: y * 20, width: 20, height: 20)) } }
            card.setFillColor(CGColor(srgbRed: 0.095, green: 0.106, blue: 0.137, alpha: 1)); card.fill(CGRect(x: 470, y: 200, width: 322, height: 300))
            for (i, s) in ["010-0000-1234", "seoyun@example.com", "4242 4242 4242 4242"].enumerated() {
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white]))
                card.textPosition = CGPoint(x: 768 - CTLineGetTypographicBounds(l, nil, nil, nil), y: 400 - Double(i) * 41); CTLineDraw(l, card)
            }
            let a = back.makeImage()!, b = card.makeImage()!, all = CGRect(x: 0, y: 0, width: W, height: H)
            for i in 0..<180 {
                let t = Double(i) / 60, k = max(0, min(1, (t - out) / (end - out))); var p: CVPixelBuffer?
                CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &p); CVPixelBufferLockBaseAddress(p!, [])
                let c = CGContext(data: CVPixelBufferGetBaseAddress(p!), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                c.draw(a, in: all); c.setAlpha(1 - k * k * (3 - 2 * k)); if k < 1 { c.draw(b, in: all) }
                if settle, k >= 1, t < end + 0.9 { c.setAlpha(1); c.setFillColor(gray: i % 2 == 0 ? 0.1 : 0.22, alpha: 1); c.fill(CGRect(x: 20, y: 640, width: 60, height: 40)) }
                CVPixelBufferUnlockBaseAddress(p!, []); try await writer.add(p!, at: CMTime(value: Int64(i), timescale: 60))
            }
            try await writer.finish(at: CMTime(value: 180, timescale: 60))
            guard let r = await SecretScan.run(url, 0...3, book: .init()) else { check("사라지는 창", false, "읽지 못함"); return }
            let all3 = r.found.spots, last = { (w: Int) in all3.filter { $0.word == w }.map(\.end).max() ?? 0 }
            check("서서히 사라지는 창의 글 셋을 찾음", Set(all3.map(\.word)).count == 3, "\(all3.count)")
            check("거의 사라질 때까지 가림", (0..<3).allSatisfy { last($0) > end - 0.07 }, "\((0..<3).map(last))")
            check("창이 사라지면 가림도 끝남", all3.allSatisfy { $0.end < end + 0.05 }, "\(all3.map { ($0.start, $0.end, $0.w) }) 단계 \(r.steps.map { ($0.t, $0.kind) }) 글 \(r.book.names.values.sorted())")
            check("제자리에서 사라지면 줄을 통째로 덮지 않음", all3.allSatisfy { $0.w < 0.5 }, "\(all3.map { ($0.start, $0.w) })")
        } catch { check("사라지는 창", false, "\(error)") }
    }
    /// 어두운 이름표에 바짝 붙은 글과, 조금 흐린 글. 글자는 자홍색이라 상자 밖에 남은 것을 화소로 센다.
    private static func hard(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let W = 2400, H = 900; guard let c = Renderer.bitmap(W, H) else { return }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        func text(_ c: CGContext, _ s: String, _ x: Double, _ y: Double, _ z: Double, _ color: NSColor) -> CGRect {
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: z), .foregroundColor: color]))
            c.textPosition = CGPoint(x: x, y: y); CTLineDraw(l, c); return CTLineGetBoundsWithOptions(l, .useGlyphPathBounds).offsetBy(dx: x, dy: y)
        }
        let pale = NSColor(srgbRed: 1, green: 0.48, blue: 0.88, alpha: 1)
        for (i, z) in [20.0, 24, 26, 28, 32].enumerated() {
            let y = Double(H) - 120 - Double(i) * 150, s = mail(i * 7 + 3), r = text(c, s, 100, y, z, pale)
            c.setFillColor(CGColor(gray: 0.11, alpha: 1)); c.fill(CGRect(x: r.minX - 4, y: r.minY - 10, width: r.width + 8, height: r.height + 20)); _ = text(c, s, 100, y, z, pale)
        }
        // 가로로 색이 변하는 단추 위의 흰 글. 글자가 상자 밖으로 빠지면 안 된다.
        if let g = Renderer.bitmap(700, 200) {
            g.setFillColor(CGColor(gray: 0.08, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 700, height: 200))
            let r = text(g, "Continue with email", 100, 90, 30, .white), a = r.insetBy(dx: -8, dy: -8)
            for x in 0..<Int(a.width) { g.setFillColor(CGColor(gray: 0.45 + 0.45 * sqrt(Double(x) / a.width), alpha: 1)); g.fill(CGRect(x: a.minX.rounded() + Double(x), y: a.minY, width: 1, height: a.height)) }
            _ = text(g, "Continue with email", 100, 90, 30, .white)
            let box = TextLines.fit([r.insetBy(dx: -4, dy: -4)], in: g.makeImage()!)[0]
            check("색이 변하는 단추의 글도 빠지지 않음", box.minX <= r.minX + 2 && box.maxX >= r.maxX - 2 && box.minY <= r.minY + 2 && box.maxY >= r.maxY - 2, "\(box) \(r)")
        }
        let soft = CIFilter.gaussianBlur()
        if let b = Renderer.bitmap(1000, H) {
            b.setFillColor(CGColor(gray: 1, alpha: 1)); b.fill(CGRect(x: 0, y: 0, width: 1000, height: H))
            for (i, z) in [26.0, 28, 32].enumerated() { _ = text(b, mail(i * 5 + 1), 100, Double(H) - 120 - Double(i) * 150, z, ink) }
            soft.inputImage = CIImage(cgImage: b.makeImage()!).clampedToExtent(); soft.radius = 1.2
            if let i = CIContext().createCGImage(soft.outputImage!, from: CGRect(x: 0, y: 0, width: 1000, height: H)) { c.draw(i, in: CGRect(x: 1200, y: 0, width: 1000, height: H)) }
        }
        guard let i = c.makeImage() else { return }
        let all = await Privacy.scan(i), dark = all.filter { $0.rect.minX < 1200 }, faint = all.filter { $0.rect.minX >= 1200 }
        c.setFillColor(CGColor(gray: 0, alpha: 1)); for f in all { c.fill(f.rect) }
        guard let done = c.makeImage() else { return }
        try? Library.writePNG(done, to: dir.appendingPathComponent("secret-hard.png"), scale: 1)
        // 글자 인식이 통째로 못 읽는 줄도 있다. 읽은 줄은 둘레에 한 점도 남지 않아야 한다.
        let left = dark.map { f in done.cropping(to: CGRect(x: f.rect.minX - 40, y: Double(H) - f.rect.maxY - 30, width: f.rect.width + 80, height: f.rect.height + 60)).map(pink) ?? -1 }
        check("어두운 이름표에 붙은 글도 빈틈없이 덮음", dark.count >= 3 && left.allSatisfy { (0...4).contains($0) }, "\(dark.map(\.text)) \(left)")
        check("조금 흐린 글도 찾음", faint.count >= 2, "\(faint.count)")
    }
    private static func rules(_ check: (String, Bool, String) -> Void) {
        let good: [(String, Privacy.Kind)] = [("SSN 219-09-9999", .id), ("IBAN GB82 WEST 1234 5698 7654 32", .bank), ("DE89370400440532013000", .bank), ("CPF 529.982.247-25", .id), ("DNI 12345678Z", .id), ("NI QQ 12 34 56 C", .id), ("11010519491231002X", .id), ("携帯 090-1234-5678", .phone), ("Tel 01 23 45 67 89", .phone), ("call 07700 900123", .phone)]
        let missed = good.filter { g in !Privacy.find(in: g.0).contains { $0.kind == g.1 } && !g.0.hasPrefix("NI QQ") }
        check("다른 나라의 번호도 찾음", missed.isEmpty, "\(missed.map(\.0))")
        let bank = "ES91 2100 0418 4502 0005 1332", tails = ["", " EUR", " EUR 120.00", " BIC", " BIC CAIXESBB", " CAIXESBBXXX", " Bank"].filter { t in
            let line = "IBAN " + bank + t, hits = Privacy.find(in: line).filter { $0.kind == .bank }
            return hits.count != 1 || String(Array(line)[hits[0].range]) != bank
        }
        check("계좌번호 뒤에 낱말이 이어져도 찾음", tails.isEmpty, "\(tails)")
        let plain = ["000-12-3456", "GB82 WEST 1234 5698 7654 33", "529.982.247-26", "12345678A", "110105194912310021", "2026-12-31", "1.234.567-89", "버전 12.34.56", "주문 20261231", "3 000 000 원"]
        let wrong = plain.filter { !Privacy.find(in: $0).isEmpty }
        check("번호처럼 보이는 것은 그냥 둠", wrong.isEmpty, "\(wrong)")
    }
    private static func sums(_ check: (String, Bool, String) -> Void) {
        let a = SecretTrail.shots([(0, 0, [1, 2], []), (1, 1, [1, 2, 3], []), (2, 2, [3, 4], [4]), (3, 3, [4, 5], []), (4, 4, [], []), (5, 5, [1], []), (6, nil, [9], [9])])
        check("모두 한 번은 나오는 적은 장면", a.map(\.t) == [1, 3, 6] && a.map(\.doubt) == [false, false, true], "\(a)")
        // 1초와 4초에 멈춰 있고 그 사이는 넘어가는 중이다. 5는 넘어가는 동안에만 보인다.
        let b = SecretTrail.shots([(1, 2, [1, 2], []), (2.1, 2.1, [1, 2, 3], []), (2.4, 2.45, [3, 5], []), (4, 4.2, [3, 4], [])])
        check("멈춰 있는 장면을 먼저 고름", b.map(\.t) == [1.1, 2.4, 4.1] && b.map(\.places) == [[1, 2], [3, 5], [3, 4]], "\(b)")
        // 지나간 줄은 화면이 바뀌어도 다시 덮지 않는다. 보이던 줄만 덮는다.
        let pane = CGRect(x: 0, y: 0.1, width: 1, height: 0.9), sheet = GlideWatch.Sheet(h: 100, v: [UInt8](repeating: 250, count: 100 * GlideWatch.cols))
        func f(_ n: Int, _ y: Double) -> SecretTrail.Found { .init(kind: .email, text: "user\(n)@moa.travel", rect: CGRect(x: 0.2, y: y, width: 0.2, height: 0.03)) }
        var trail = SecretTrail(from: 0, book: .init()); let steps: [Glide.Step] = [.init(t: 1, kind: .move, dy: -0.4, rect: pane), .init(t: 3, kind: .cut, rect: .unit)]
        trail.see(0, sheet, [f(1, 0.3)], steps: [], stir: nil) { _ in nil }; trail.see(1, sheet, [f(2, 0.5)], steps: [steps[0]], stir: 0.9) { _ in 0.9 }
        trail.see(3.2, sheet, [], steps: steps, stir: 2.9) { _ in 2.9 }
        let wide = trail.result(to: 4, done: true).spots.filter { $0.h > 0.5 && $0.end > 2 }
        check("오래전에 지나간 줄은 다시 덮지 않음", wide.isEmpty, "\(wide.count)")
        links(check)
        func s(_ w: Int, _ p: Int, _ k: Privacy.Kind, _ a: Double, _ b: Double) -> Secret { Secret(kind: k.rawValue, word: w, place: p, start: a, end: b, at: a, x: 0.1, y: 0.1, w: 0.2, h: 0.05) }
        var all = Secrets(); all.spots = [s(0, 0, .email, 0, 4), s(0, 0, .email, 6, 8), s(1, 1, .email, 0, 9), s(2, 2, .phone, 2, 5)]; all.seen = [.init(start: 0, end: 10)]; all.shots = [.init(t: 3, places: [0, 2])]
        // 같은 글 셋: 계속 있던 것, 그때 막 나타난 것, 곧 나타나 미리 덮인 것.
        var two = Secrets(); two.spots = [s(0, 0, .email, 0, 9), s(0, 0, .email, 3 - Secrets.lead, 9), s(0, 0, .email, 3.03 - Secrets.lead, 9), s(0, 0, .email, 0, 3 + Secrets.tail)]
        check("막 나타난 같은 글도 그림에서 가림", two.here(.init(t: 3, places: [0])).map(\.id) == two.spots.prefix(2).map(\.id), "")
        check("장면마다 보이는 곳을 셈", all.count(all.shots[0]) == 2, "")
        check("다시 나온 것은 하나로 셈", all.count == 3 && all.count(.email) == 2, "\(all.count)")
        all.bare = [0]; check("같은 글은 한꺼번에 빠짐", all.count == 2 && all.spared.map(\.word) == [0], "\(all.count)")
        all.mute = [Privacy.Kind.email.rawValue]; check("종류를 끄면 모두 빠짐", all.count == 1 && all.spared.isEmpty, "\(all.count)")
        var w = MovieNote.Work(); w.secrets = all; w.move(Shift([(0, 3.5, 0), (3.5, 10, 6)]), from: Stock(own: 10)); let m = w.secrets!
        let got = m.spots.map { [$0.start, $0.end] }, due: [[Double]] = [[0, 3.5], [0, 3.5], [2, 3.5], [6, 6.5], [6, 11.5], [6, 7.5], [8.5, 10.5]]
        check("영상이 나뉘면 나뉜 곳도 가림", got.count == due.count && due.allSatisfy { d in got.contains { zip($0, d).allSatisfy { abs($0 - $1) < 1e-6 } } } && Set(m.spots.map(\.id)).count == 7, "\(got)")
        check("새로 이은 곳은 찾지 않은 것으로 앎", m.misses(12.5) && !all.misses(10) && m.shots.map(\.t) == [3], "\(m.seen)")
        // 자리를 읽은 장면이 빠져도 어느 장면이었는지는 남는다.
        var cut = MovieNote.Work(); cut.secrets = all; cut.move(Shift([(3, 10, 0)]), from: Stock(own: 10))
        check("장면을 빼도 자리를 읽은 때를 앎", cut.secrets!.spots.map(\.root) == [Root(file: nil, t: 0), Root(file: nil, t: 0), Root(file: nil, t: 2), nil], "\(cut.secrets!.spots.map(\.root))")
        var full = MovieNote.Work(); full.secrets = all; full.refill(0, Stock(own: 10), from: CGRect(x: 0.25, y: 0, width: 0.5, height: 1), to: CGRect(x: 0, y: -0.5, width: 1, height: 2))
        let put = full.secrets!.spots[0].rect; check("화면을 채우면 찾은 곳도 함께 커짐", abs(put.minX + 0.3) < 1e-9 && abs(put.width - 0.4) < 1e-9 && abs(put.minY + 0.3) < 1e-9 && abs(put.height - 0.1) < 1e-9, "\(put)")
        var bad = all; bad.spots[1].x = .nan; bad.spots[2].end = 99; bad.spots[3].kind = 88
        check("깨진 것은 버림", bad.checked(10)?.spots.map(\.id) == [all.spots[0].id], "")
        let old = try? JSONDecoder().decode(MovieNote.Work.self, from: JSONEncoder().encode(w)); check("적었다 읽어도 같음", old == w, "")
    }

    /// 읽지 못한 때를 화소와 스크롤로 잇는 셈. 글마다 무늬가 다른 작은 화면으로 본다.
    private static func links(_ check: (String, Bool, String) -> Void) {
        let h = 400, high = 24.0 / 400
        func page(_ all: [(n: Int, row: Int)]) -> GlideWatch.Sheet {
            var v = [UInt8](repeating: 250, count: h * GlideWatch.cols)
            for (n, row) in all { for y in 0..<24 where row + y < h { for x in 0..<12 { var k = UInt64(n * 7919 + y / 3 * 131 + x * 17 + 5) &* 0x9E37_79B9_7F4A_7C15; k ^= k >> 29; v[(row + y) * GlideWatch.cols + 10 + x] = UInt8(60 + k % 180) } } }
            return .init(h: h, v: v)
        }
        func f(_ n: Int, _ row: Int) -> SecretTrail.Found { .init(kind: .email, text: "user\(n)@moa.travel", rect: CGRect(x: 10.0 / 48, y: Double(row) / 400, width: 0.25, height: high)) }
        func over(_ t: SecretTrail, _ at: Double, _ steps: [Glide.Step] = []) -> [CGRect] { t.result(to: 9, done: true).spots.filter { $0.start <= at && $0.end > at }.map { $0.rides ? SecretTrail.move($0.rect, steps, from: $0.at, to: at).0 : $0.rect } }
        func covers(_ r: [CGRect], _ row: Int) -> Bool { r.contains { $0.minY <= Double(row) / 400 + 1e-6 && $0.maxY >= Double(row) / 400 + high - 1e-6 } }
        let turn = Glide.Step(t: 1, kind: .cut, rect: .unit), pane = CGRect(x: 0, y: 0.1, width: 1, height: 0.9)
        // 창이 떴다 닫힌 뒤 글이 조금 어긋난 자리에 있고, 인식은 놓쳤다.
        var a = SecretTrail(from: 0, book: .init()); a.see(0, page([(1, 120)]), [f(1, 120)], steps: [], stir: nil) { _ in nil }
        a.see(1.2, page([]), [], steps: [turn], stir: 1) { _ in 1 }; a.see(2.2, page([(1, 126)]), [], steps: [turn, .init(t: 2, kind: .cut, rect: .unit)], stir: 2) { _ in 2 }
        check("어긋난 만큼 가림막도 옮김", covers(over(a, 2.5), 126) && over(a, 1.5).isEmpty, "\(over(a, 2.5)) \(over(a, 1.5))")
        // 창이 떠 있을 때 읽은 줄을 창이 닫힌 뒤에도, 스크롤된 뒤에도 놓쳤다. 스크롤된 자리에서 알아본다.
        var g = SecretTrail(from: 0, book: .init()); let down = [turn, Glide.Step(t: 2, kind: .back, rect: .unit, from: 1), Glide.Step(t: 3, kind: .move, dy: 0.3, rect: pane)]
        g.see(1.2, page([(1, 120)]), [f(1, 120)], steps: [turn], stir: 1) { _ in 1 }; g.see(3.2, page([(1, 240)]), [], steps: down, stir: 2) { _ in 2 }
        check("창이 닫힌 뒤 스크롤된 만큼 옮겨서 알아봄", covers(over(g, 3.5, down), 240), "\(over(g, 3.5, down))")
        // 스크롤로 화면 밖에 나간 줄이, 창이 떴다 닫히고 다른 창이 또 떴다 닫힌 뒤 스크롤되어 돌아왔다.
        let gone: [Glide.Step] = [.init(t: 1, kind: .move, dy: -0.4, rect: pane), .init(t: 2, kind: .cut, rect: pane), .init(t: 3, kind: .cut, rect: pane), .init(t: 4, kind: .move, dy: 0.2, rect: pane), .init(t: 5, kind: .cut, rect: pane), .init(t: 6, kind: .move, dy: 0.1, rect: pane), .init(t: 7, kind: .back, rect: pane, from: 5), .init(t: 8, kind: .move, dy: 0.2, rect: pane)]
        var h2 = SecretTrail(from: 0, book: .init()); h2.see(0, page([(1, 120)]), [f(1, 120)], steps: [], stir: nil) { _ in nil }
        h2.see(1.2, page([]), [], steps: Array(gone.prefix(1)), stir: 1) { _ in 1 }; h2.see(8.2, page([(1, 120)]), [], steps: gone, stir: 2) { _ in 2 }
        check("나갔다가 창이 닫힌 뒤 돌아온 줄도 알아봄", covers(over(h2, 8.5, gone), 120), "\(over(h2, 8.5, gone))")
        // 스크롤로 올라간 줄이 화면과 함께 옆으로 넘어갔다.
        var b = SecretTrail(from: 0, book: .init()); let up = Glide.Step(t: 1, kind: .move, dy: -0.3, rect: pane), turns = [up] + (0..<5).map { Glide.Step(t: 2 + Double($0) * 0.1, kind: .cut, rect: .unit) }
        b.see(0, page([(1, 240)]), [f(1, 240)], steps: [], stir: nil) { _ in nil }; b.see(1.1, page([(1, 120)]), [f(1, 120)], steps: [up], stir: 1) { _ in 1 }; b.see(2.5, page([]), [], steps: turns, stir: 2) { _ in 2 }
        let row = b.result(to: 9, done: true).spots.filter { !$0.rides && $0.w == 1 }
        check("넘어가는 동안에는 스크롤된 자리의 줄을 덮음", !row.isEmpty && row.allSatisfy { abs($0.y - 0.3) < 0.01 }, "\(row.map(\.y))")
        // 머리글이 있던 화면에서 다른 화면이 되었다. 머리글이 있던 자리의 글도 놓치면 이어야 한다.
        var c = SecretTrail(from: 0, book: .init()); let first = [Glide.Step(t: 0.5, kind: .move, dy: -0.3, rect: pane), turn], then = first + [.init(t: 2, kind: .cut, rect: CGRect(x: 0, y: 0, width: 1, height: 0.5))]
        c.see(0, page([(2, 300)]), [f(2, 300)], steps: [], stir: nil) { _ in nil }; c.see(1.2, page([(1, 12)]), [f(1, 12)], steps: first, stir: 1) { _ in 1 }; c.see(2.2, page([(1, 12), (3, 200)]), [], steps: then, stir: 2) { _ in 2 }
        check("화면이 바뀌면 머리글이 있던 자리도 이음", covers(over(c, 3), 12), "\(over(c, 3))")
        // 머리글 뒤에 거의 숨은 줄은 머리글이 그대로여도 남은 것이 아니다.
        let bar = [(n: 9, row: 16)], hide = [Glide.Step(t: 1, kind: .move, dy: -0.2, rect: pane)]
        var d = SecretTrail(from: 0, book: .init()); d.see(0, page(bar + [(1, 105)]), [f(1, 105)], steps: [], stir: nil) { _ in nil }; d.see(1.2, page(bar), [], steps: hide, stir: 1) { _ in 1 }
        d.see(2.2, page(bar + [(4, 200)]), [f(4, 200)], steps: hide + [.init(t: 2, kind: .cut, rect: .unit)], stir: 2) { _ in 2 }
        check("머리글 무늬를 숨은 글로 보지 않음", over(d, 3).allSatisfy { $0.minY > 0.3 }, "\(over(d, 3))")
        if ProcessInfo.processInfo.environment["PEEKO_SEED"] != nil {
            var e = SecretTrail(from: 0, book: .init()), steps: [Glide.Step] = []; let from = ProcessInfo.processInfo.systemUptime
            for i in 0..<120 { let all = (0..<10).map { (n: i * 10 + $0, row: 10 + $0 * 38) }; if i > 0 { steps.append(.init(t: Double(i), kind: .cut, rect: .unit)) }; e.see(Double(i) + 0.1, page(all), all.map { f($0.n, $0.row) }, steps: steps, stir: i > 0 ? Double(i) : nil) { _ in Double(i) }; if i % 30 == 29 { print("LONG", i, ProcessInfo.processInfo.systemUptime - from) }; _ = e.result(to: Double(i) + 0.1) }
        }
    }

    private static func window(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("열기", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close(); m.close() }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("secret-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func key(_ c: String, _ code: UInt16) async { _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await Moment.pass(300) }
        await Moment.pass(600)
        guard let v = find(host, MovieStage.Screen.self) else { check("영상 자리", false, ""); return }
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { v.tick(); await Moment.pass(16) } }
        func at(_ x: Double, _ y: Double) -> CGPoint { let r = v.room; return v.convert(CGPoint(x: r.minX + x * r.width, y: r.maxY - y * r.height), to: nil) }
        func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); await run(100) }

        m.toggle(.sign); m.setSign(.veil); m.seek(2.4); await run(300); snap("before")
        let from = Moment.now, limit: Double = 60 * Double(SelfTest.patient(1)); m.findSecrets()
        var partial = 0, follows = 0, shot = false, most = 0
        while let h = m.hunt, Moment.now - from < limit {
            if h.found.count > 0 { partial += 1; if abs(m.time - h.read) < 0.05 || Motion.still { follows += 1 } }
            most = max(most, h.found.shots.map { $0.places.count - h.found.count($0) }.max() ?? 0)
            if h.found.shots.count > 2, !shot { shot = true; await run(250); snap("hunt") }
            await run(16)
        }
        let took = Moment.now - from
        guard let s = m.secrets else { check("찾기", false, "없음 \(took)"); return }
        check("찾는 동안 결과가 채워짐", partial > 2 && follows > 0 && shot, "\(partial) \(follows)")
        check("찾는 중에도 장면마다 다 셈", most == 0, "\(most)")
        check("다 찾으면 보던 때로", abs(m.time - 2.4) < 0.05, "\(m.time)")
        print(String(format: "      찾기 %.2f초, %d곳, 장면 %d, 구간 %d", took, s.count, s.shots.count, s.spots.count), s.kinds.map { "\($0.name) \(s.count($0))" })
        check("종류마다 찾음", Set(s.kinds.map(\.rawValue)) == Set([Privacy.Kind.email, .phone, .card, .id].map(\.rawValue)), "\(s.kinds)")
        // 잘못 읽은 글은 따로 센다. 정말 다른 번호일 수 있어 합치면 안 되고, 둘 다 가려진다. macOS마다 잘못 읽는 글이 달라 그만큼은 빼고 센다.
        let odd = misread(m.secretNames.values), phones = s.count(.phone)
        if odd > 0 { print("INFO  잘못 읽은 글 \(odd)개") }
        check("같은 곳을 두 번 세지 않음", (0...odd).contains(s.count - 55) && (0...odd).contains(s.count(.email) + phones - 53) && s.count(.card) == 1, "\(s.count) \(s.count(.phone)) \(reads(m.secretNames))")
        check("장면은 몇 개로 추림", (3...8).contains(s.shots.count), "\(s.shots.map(\.t))")
        // 화면이 바뀌는 사이에는 앞뒤를 함께 덮지만, 훑어볼 그림에는 그 장면의 것만 한 번씩 보여야 한다.
        let drawn = s.shots.map { v in SignFilm.shown(m.secretItems(v).filter { $0.word! >= 0 }, m.reel.joined(v.t), v.t, view: .unit, card: size, source: size, live: false).count }, told = s.shots.map { s.count($0) }
        check("훑어볼 그림에는 그 장면의 것만", zip(drawn, told).allSatisfy { (0...odd).contains($0 - $1) } && told.allSatisfy { $0 > 0 && $0 <= 30 }, "\(drawn) \(told) \(s.shots.map(\.t))")
        // 같은 글이 두 줄에 있으면 두 줄 모두 가린다.
        var twin = s; let first = s.spots.first { $0.rides && $0.place >= 0 && s.shots[0].places.contains($0.place) && $0.start <= s.shots[0].t && $0.end > s.shots[0].t + 0.1 }!; var two = first; two.id = UUID(); two.x = 0.8; two.at += 0.001; twin.spots.append(two)
        m.secrets = twin; check("같은 글이 두 줄이면 그림에서도 둘 다 가림", Set(m.secretItems(s.shots[0]).map(\.sign.id)).isSuperset(of: [first.id, two.id]), ""); m.secrets = s
        check("찾은 것은 한 번에 되돌림", m.done.count == 1, "\(m.done.count)"); m.undo(); check("되돌리면 모두 풀림", m.secrets == nil && !m.changed, ""); m.redo(); check("다시 하면 돌아옴", m.secrets == s, "")
        check("보던 스크롤 기록도 채워짐", m.main.glide.gaps(0, m.duration).isEmpty && m.gliding == nil, "\(m.main.glide.seen)")
        m.openSecrets(); await run(900); snap("found")
        check("줄은 하나만", m.signRoom == 1 && m.lanes.contains(.sign) && m.bars(.sign, m.ruler(m.stripWidth)).count == 1, "\(m.signRoom)")

        // 가린 곳을 하나씩 뺀다.
        let done = m.done.count, item = SignFilm.shown(m.secretItems.on, m.reel.joined(m.time), m.time, view: .unit, card: size, source: size, live: false).first { $0.word! >= 0 && $0.rect.minX < 400 && $0.rect.minY > 200 }!
        func hover(_ p: CGPoint) { v.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
        let spot = at(item.rect.midX / size.width, item.rect.midY / size.height), before = s.count
        hover(spot); await run(150); check("포인터를 올리면 비쳐 보임", m.secretOver == item.word, "\(String(describing: m.secretOver))"); snap("over")
        await click(spot); check("누르면 그 글만 빠짐", m.secrets!.bare == [item.word!] && m.secrets!.count < before && m.secrets!.count >= before - 2 && !m.playing && m.signs.isEmpty, "\(m.secrets!.count)")
        hover(at(0.02, 0.98)); await run(400); snap("spared"); check("뺀 글의 이름이 보임", m.secrets!.spared.count == 1 && m.secretNames[item.word!]?.contains("@") == true, "")
        await click(spot); check("다시 누르면 가려짐", m.secrets!.bare.isEmpty && m.done.count == done + 2, "")
        m.setSecrets(.email, false); check("종류를 끄면 모두 빠짐", m.secrets!.count(.email) == 0 && m.secrets!.count(.phone) == phones, ""); m.toggleSecret(m.secrets!.spots.first { $0.kind == 1 && $0.word >= 0 }!.word); m.setSecrets(.phone, true); check("종류를 켜면 뺀 것도 가림", m.secrets!.count(.phone) == phones, ""); m.setSecrets(.email, true); check("켜면 처음과 같음", m.secrets == s, "")
        hover(at(0.02, 0.98))

        // 훑어보기
        m.tourSecrets(); await run(900); let one = m.tour; snap("tour"); await run(700)
        check("장면을 차례로 넘김", one == 1 && m.tour == 2 && m.secretShot == 2, "\(String(describing: one)) \(String(describing: m.tour))")
        m.seek(0.3); await run(120); check("다른 데를 만지면 멈춤", m.tour == nil && abs(m.time - 0.3) < 0.05, "\(m.time)")
        // 빠진 곳은 바로 끌어 덮고, 놓으면 찾은 것으로 돌아온다.
        let a = at(0.03, 0.12), b = at(0.12, 0.2); mouse(.leftMouseDown, a); for i in 1...6 { mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 6, y: a.y + (b.y - a.y) * CGFloat(i) / 6)); await run(16) }; mouse(.leftMouseUp, b); await run(150)
        check("끌면 가림막이 더해짐", m.signs.count == 1 && m.signs[0].kind == .veil && m.pickedMark != nil && m.signRoom == 2, "\(m.signs.count)"); await run(200); snap("more")
        await key("\u{1b}", 53); check("Esc로 놓으면 찾은 것으로", m.pickedSign == nil && m.secretOpen && m.side == .sign, ""); await key("\u{1b}", 53); check("한 번 더 누르면 표시로", !m.secretOpen && m.side == .sign, ""); m.undo()
        await run(200); snap("veil"); await click(spot); check("가린 곳을 눌러도 열림", m.secretOpen && !m.playing, "")

        // 저장
        let out = dir.appendingPathComponent("secret-out.mov"); try? FileManager.default.removeItem(at: out)
        try await m.render(to: out)
        async let raw = bare(url, 0.5, 8.9), left = bare(out, 1.0 / 30, 8.95, dir: dir)
        let (r, l) = try await (raw, left)
        check("원본에는 있음", r.bad.count > 10, "\(r.bad.count)")
        check("저장한 영상 어디에도 드러나지 않음", l.bad.isEmpty, "\(l.bad.count)장 \(l.bad.prefix(30))")
        let last = try await dark(out, 8.5), page = try await dark(out, 7), had = try await dark(url, 7)
        check("없어진 뒤에는 남아 가리지 않음", last < 0.02, "\(last)"); check("다른 글은 그대로", page - had < 0.05, "\(had) \(page)")
        let gif = dir.appendingPathComponent("secret.gif"); try? FileManager.default.removeItem(at: gif); try await m.gifRecipe(4)(gif)
        let g = CGImageSourceCreateWithURL(gif as CFURL, nil)!, worst = (0..<CGImageSourceGetCount(g)).map { pink(CGImageSourceCreateImageAtIndex(g, $0, nil)!) }.max() ?? -1
        check("GIF에도 드러나지 않음", worst >= 0 && worst < 13, "\(worst)")

        // 적어 두고 다시 열기
        let work = m.now; m.keep(); MovieNote.flush(); let again = await MovieModel.load(url)
        check("다시 열어도 그대로", again?.secrets == work.secrets && again?.secretNames.isEmpty == true, ""); again?.close()
        let names = m.secretNames.values.filter { $0.count > 6 }, text = Ties.find(url).flatMap { try? String(contentsOf: $0.work, encoding: .utf8) } ?? ""
        check("읽은 글은 적어 두지 않음", !text.isEmpty && !names.isEmpty && !names.contains { text.contains($0) }, "\(text.count)")
        m.removeSecrets(); check("지우면 모두 풀림", m.secrets == nil && !m.secretOpen, "")

        // 찾는 중에 다른 것을 만지면 그 자리에 머물고, 저장하면 다 찾을 때까지 기다린다.
        m.findSecrets(); while m.hunt?.found.count == 0 { await run(16) }
        m.seek(8.2); for _ in 0..<SelfTest.patient(60) where m.hunt?.trail != nil { await run(50) }; check("다른 데를 보면 따라가지 않음", abs(m.time - 8.2) < 0.05 && m.hunt?.trail == nil, "\(m.time)")
        try await m.glided(); check("저장은 다 찾은 뒤에", m.hunt == nil && m.secrets?.count == s.count && abs(m.time - 8.2) < 0.05, "\(m.secrets?.count ?? -1)")
        m.undo(); m.findSecrets(); await run(300); m.stopHunt(); await run(300); check("그만두면 남지 않음", m.hunt == nil && m.secrets == nil && !m.secretOpen && abs(m.time - 8.2) < 0.05, "\(m.time)")
        w.appearance = NSAppearance(named: .aqua); m.redo(); m.openSecrets(); m.seek(1.9); await run(700); snap("light")
        m.removeSecrets(); m.toggle(.sign)
    }
    /// 이어 붙이고, 돌려 찍고, 잘라 내고, 빨리 감은 영상과 찾을 것이 없는 영상.
    private static func others(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        func at(_ n: String) -> URL { let u = dir.appendingPathComponent("secret-\(n).mov"); try? FileManager.default.removeItem(at: u); return u }
        let turned = at("turned"), calm = at("calm")
        try await film(turned, 0..<90, turned: true); try await film(calm, 232..<count)
        guard let m = await MovieModel.load(turned) else { check("돌려 찍은 영상", false, ""); return }
        let straight = await MovieModel.load(url)
        check("돌려 찍은 영상은 세워서 다룸", m.size == straight?.size, "\(m.size)"); straight?.close()
        m.findSecrets(); try await m.hunted(); let one = at("turned-out"); try await m.render(to: one); let r = try await bare(one, 1.0 / 30, 2.95, dir: dir)
        check("돌려 찍은 영상에서도 드러나지 않음", m.secrets != nil && r.bad.isEmpty, "\(m.secrets?.count ?? -1) \(r.bad.count)장 \(r.bad.prefix(20))")
        let ran = m.main.glide.steps.filter { $0.kind == .move }.reduce(0) { $0 + $1.dy }, want = -path[89] / size.height
        check("돌려 찍은 영상에서도 스크롤을 앎", abs(ran - want) < 0.01, "\(ran) \(want)")
        let first = m.secrets?.count ?? 0; m.removeSecrets()
        // 돌려 찍은 3초 뒤에 9초짜리를 잇는다. 같은 글은 같은 번호를 쓴다.
        m.join([url]); await m.joinWork?.value; m.findSecrets(); try await m.hunted()
        check("이어 붙인 영상도 모두 찾음", (m.secrets?.count ?? 0) >= 55 && !m.secrets!.misses(m.duration), "\(first) \(m.secrets?.count ?? -1)")
        // 가운데를 잘라 내고 뒤를 두 배로 빨리 감는다.
        m.edit { m.reel.split(2.4); m.reel.split(4); m.reel.split(6.5) }
        // 이은 자리(3초)도 나뉘어 있다.
        m.removeClip(m.reel.clips[2].id); m.removeClip(m.reel.clips[1].id); m.setRate(m.reel.clips[2].id, 2)
        check("잘라 낸 장면은 훑어보지 않음", m.reel.clips.count == 3 && !m.secretShots.isEmpty && m.secretShots.allSatisfy { !(2.4..<4).contains($0.t) }, "\(m.secretShots.map(\.t))")
        let two = at("joined-out"); try await m.render(to: two); let long = try await AVURLAsset(url: two).load(.duration).seconds, j = try await bare(two, 1.0 / 30, long - 0.05, dir: dir)
        check("잇고 자르고 빨리 감아도 드러나지 않음", j.bad.isEmpty && abs(long - 7.65) < 0.2, "\(long) \(j.bad.count)장 \(j.bad.prefix(20))")
        // 스크롤된 뒤의 조각을 맨 앞으로 옮긴다.
        let late = m.reel.clips[2]; m.moveClip(2, to: 0); try await m.render(to: two); let k = try await bare(two, 1.0 / 30, long - 0.05, dir: dir)
        check("순서를 바꿔도 드러나지 않음", m.reel.clips[0].id == late.id && k.bad.isEmpty, "\(k.bad.count)장 \(k.bad.prefix(20))"); m.close()

        guard let n = await MovieModel.load(calm) else { check("없는 영상", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: n)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close(); n.close() }
        n.seek(0.5); await Moment.pass(300); n.findSecrets(); try await n.hunted(); await Moment.pass(400); EditorTest.snapshot(host, dir.appendingPathComponent("secret-none.png"))
        check("없으면 없다고 알림", n.secretNone && n.secretOpen && n.secrets == nil && !n.changed && abs(n.time - 0.5) < 0.05, "\(n.time)")
        n.closeSecrets(); check("닫으면 표시로", !n.secretOpen && n.side == .sign, "")
        // 찾는 도중에 저장을 눌렀는데 영상을 읽지 못하면, 가리지 못한 채 저장하지 않는다.
        let away = at("away"); n.findSecrets(); try FileManager.default.moveItem(at: calm, to: away)
        var refused = false; do { try await n.glided() } catch { refused = error is CaptureError }
        check("찾지 못했으면 저장하지 않음", refused && n.secrets == nil && n.hunt == nil, ""); try FileManager.default.moveItem(at: away, to: calm)
        n.findSecrets(); var fine = true; do { try await n.glided() } catch { fine = false }; check("다시 찾으면 저장됨", fine, "")
    }
    /// 거의 검은 화소의 몫.
    private static func dark(_ url: URL, _ t: Double) async throws -> Double {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        guard let c = Renderer.bitmap(i.width, i.height) else { return 1 }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return 1 }
        var n = 0; for y in 0..<i.height { for x in 0..<i.width { let q = y * c.bytesPerRow + x * 4; if p[q] < 40, p[q + 1] < 40, p[q + 2] < 40 { n += 1 } } }
        return Double(n) / Double(i.width * i.height)
    }
}
