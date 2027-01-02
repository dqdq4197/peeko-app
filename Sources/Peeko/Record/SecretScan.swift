import AVFoundation
import CoreImage

/// 영상을 처음부터 넘기며 개인정보를 찾는다. 글자는 화면이 바뀐 장면에서만 읽고, 스크롤도 함께 적는다. 이 Mac 안에서만 읽는다.
enum SecretScan {
    struct Report: Sendable { var t: Double, found: Secrets, steps: [Glide.Step], book: SecretTrail.Book, reads: Int }
    /// 화면이 멈춘 것으로 보는 동안과, 계속 바뀔 때 다시 읽는 사이. 글자를 치는 것처럼 조금씩 바뀔 때는 더 기다린다.
    static let calm = (big: 0.12, small: 0.5), wait = (big: 0.25, small: 1.0)

    /// 파일의 r 동안에서 찾는다. 글자는 eyes로 읽는다. 읽을 수 없으면 nil. 읽은 장면마다 tell을 부르고 기다린다.
    static func run(_ url: URL, _ r: ClosedRange<Double>, book: SecretTrail.Book, read eyes: @Sendable (CGImage) async -> [Privacy.Finding] = Privacy.scan, tell: @Sendable (Report) async -> Void = { _ in }) async -> Report? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let turn = try? await track.load(.preferredTransform) else { return nil }
        let range = CMTimeRange(start: CMTime(seconds: max(0, r.lowerBound - 0.05), preferredTimescale: 600_000), end: CMTime(seconds: r.upperBound + 0.05, preferredTimescale: 600_000))
        let eye = Eye(turn), squared = GlideWatch.squared(turn)
        var watch = GlideWatch(), trail = SecretTrail(from: r.lowerBound, book: book), reads = 0
        var old: GlideWatch.Sheet?, held: (b: CVPixelBuffer, t: Double, sheet: GlideWatch.Sheet)?, stir = Stir(), read = -Double.infinity, seen = 0

        func look(_ b: CVPixelBuffer, _ t: Double, _ sheet: GlideWatch.Sheet) async {
            let steps = squared ? watch.steps.filter { $0.t <= t + 1e-6 } : []
            // 조금만 바뀌었으면 그 줄들만 다시 읽는다.
            let band = reads == 0 || stir.moved ? CGRect.unit : stir.band(sheet.h)
            guard let image = eye.image(b, band) else { return }
            let all = await eyes(image).map { f -> SecretTrail.Found in
                let w = CGFloat(image.width), h = CGFloat(image.height)
                return .init(kind: f.kind, text: f.text, rect: CGRect(x: f.rect.minX / w, y: band.minY + (1 - f.rect.maxY / h) * band.height, width: f.rect.width / w, height: f.rect.height / h * band.height), sure: f.sure)
            }
            trail.see(t, sheet, all, steps: steps, stir: stir.from, touched: { stir.first($0, sheet.h) })
            reads += 1; read = t; stir = Stir()
            await tell(Report(t: t, found: trail.result(to: max(t, r.lowerBound)), steps: steps, book: trail.book, reads: reads))
        }
        do {
            let tape = try await Tape.pictures(asset, track, range)
            while let s = try await tape.next() {
                guard let b = s.imageBuffer else { continue }
                if Task.isCancelled { return nil }
                let t = s.presentationTimeStamp.seconds, sheet = autoreleasepool { GlideWatch.sheet(b, turn) ?? eye.sheet(b) }
                guard let was = old, was.h == sheet.h else {
                    old = sheet; watch.see(sheet, t); held = (b, t, sheet); await look(b, t, sheet); continue
                }
                // 앞의 장면이 이만큼 그대로 있었다.
                if let h = held, stir.from != nil, t - stir.last > (stir.big ? calm.big : calm.small) { await look(h.b, h.t, h.sheet) }
                let diff = GlideWatch.changes(was, sheet)
                seen = watch.steps.count; watch.see(sheet, t)
                if diff.at.count > 5 {
                    let new = watch.steps[seen...]
                    // 화면이 통째로 넘어가는데 앞의 것을 아직 읽지 않았으면 먼저 읽는다.
                    if let h = held, stir.from != nil, new.contains(where: { $0.kind != .move }), h.t - read > 0.08 { await look(h.b, h.t, h.sheet) }
                    // 앞의 장면을 읽은 다음에 더한다. 먼저 더하면 그때 함께 지워져, 밀려 나가는 화면이 제자리에서 흐려진 것으로 보인다.
                    trail.pass(t, sheet); stir.add(diff.at, t, sheet.v.count, new)
                    old = sheet
                }
                held = (b, t, sheet)
                guard stir.from != nil else { continue }
                // 스크롤은 내용이 다 지나가기 전에만 읽으면 된다. 그 밖의 것은 틈틈이 읽는다.
                if stir.slid > 0.3 || stir.other && t - max(read, stir.from!) > (stir.big ? wait.big : wait.small) { await look(b, t, sheet) }
            }
            if let h = held, stir.from != nil { await look(h.b, h.t, h.sheet) }
        } catch { return nil }
        guard reads > 0 else { return nil }
        return Report(t: r.upperBound, found: trail.result(to: r.upperBound, done: true), steps: squared ? watch.steps : [], book: trail.book, reads: reads)
    }

    /// 마지막으로 읽은 뒤에 바뀐 것.
    private struct Stir {
        var from: Double?, last = 0.0, big = false, moved = false, other = false, slid = 0.0
        private var cells: [Int32: Double] = [:], rows = (lo: Int.max, hi: -1)
        mutating func add(_ at: [Int32], _ t: Double, _ all: Int, _ new: ArraySlice<Glide.Step>) {
            if from == nil { from = t }
            last = t
            if at.count > all / 50 { big = true }
            var net = 0.0
            for s in new where s.kind == .move { net += abs(s.dy) / max(0.1, s.rect.height); moved = true }
            slid += net; if net == 0 { other = true }
            if new.contains(where: { $0.kind != .move }) { big = true }
            for i in at { let y = Int(i) / GlideWatch.cols; rows.lo = min(rows.lo, y); rows.hi = max(rows.hi, y); if cells[i] == nil { cells[i] = t } }
        }
        /// 바뀐 줄들. 글자가 잘리지 않게 위아래를 넉넉히 둔다.
        func band(_ h: Int) -> CGRect {
            guard rows.hi >= rows.lo else { return .unit }
            let a = max(0, Double(rows.lo) / Double(h) - 0.05), b = min(1, Double(rows.hi + 1) / Double(h) + 0.05)
            return b - a > 0.45 ? .unit : CGRect(x: 0, y: a, width: 1, height: b - a)
        }
        /// 그 자리가 처음 바뀐 때.
        func first(_ r: CGRect, _ h: Int) -> Double? {
            var out: Double?
            for (x, y) in GlideWatch.cells(r, h) { if let t = cells[Int32(y * GlideWatch.cols + x)] { out = min(out ?? t, t) } }
            return out
        }
    }

    /// 장면을 바로 세워 필요한 줄만 그림으로 만든다.
    private final class Eye {
        private let turn: CGAffineTransform, context = CIContext(options: [.cacheIntermediates: false])
        init(_ t: CGAffineTransform) { turn = t }
        private func upright(_ b: CVPixelBuffer) -> CIImage {
            let i = CIImage(cvPixelBuffer: b); guard !turn.isIdentity else { return i }
            // 동영상의 방향은 위에서 아래로, 그림은 아래에서 위로 잰다.
            let h = i.extent.height, flip = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h), o = i.transformed(by: flip.concatenating(turn).concatenating(CGAffineTransform(scaleX: 1, y: -1)))
            return o.transformed(by: CGAffineTransform(translationX: -o.extent.minX, y: -o.extent.minY))
        }
        func image(_ b: CVPixelBuffer, _ band: CGRect) -> CGImage? {
            autoreleasepool {
                let i = upright(b), e = i.extent, r = CGRect(x: 0, y: e.height * (1 - band.maxY), width: e.width, height: e.height * band.height).integral.intersection(e)
                return context.createCGImage(i, from: r)
            }
        }
        /// 비스듬히 돌린 영상에서 자리를 견줄 작은 그림.
        func sheet(_ b: CVPixelBuffer) -> GlideWatch.Sheet {
            autoreleasepool {
                let i = upright(b), w = Int(i.extent.width), h = Int(i.extent.height)
                var d = [UInt8](repeating: 0, count: w * h)
                d.withUnsafeMutableBytes { context.render(i, toBitmap: $0.baseAddress!, rowBytes: w, bounds: i.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) }
                return d.withUnsafeBufferPointer { GlideWatch.sheet($0.baseAddress!, w, h, w) }
            }
        }
    }
}

extension GlideWatch {
    /// r에 걸친 칸들.
    static func cells(_ r: CGRect, _ h: Int) -> [(x: Int, y: Int)] {
        let x0 = max(0, Int(r.minX * Double(cols))), x1 = min(cols - 1, Int((r.maxX * Double(cols)).rounded(.up)) - 1), y0 = max(0, Int(r.minY * Double(h))), y1 = min(h - 1, Int((r.maxY * Double(h)).rounded(.up)) - 1)
        guard x1 >= x0, y1 >= y0 else { return [] }
        return (y0...y1).flatMap { y in (x0...x1).map { ($0, y) } }
    }
    /// a의 ra와 b의 rb가 얼마나 다른지(0~1). 한 줄쯤 어긋난 것은 같은 것으로 본다. 화면 밖은 견주지 않는다.
    static func unlike(_ a: Sheet, _ ra: CGRect, _ b: Sheet, _ rb: CGRect) -> Double {
        guard a.h == b.h, a.h > 0 else { return 1 }
        let all = cells(ra, a.h), by = Int(((rb.minY - ra.minY) * Double(a.h)).rounded())
        return (-1...1).map { d in
            var n = 0, off = 0
            for (x, y) in all { let v = y + by + d; guard v >= 0, v < b.h else { continue }; n += 1; if abs(Int(a.v[y * cols + x]) - Int(b.v[v * cols + x])) > 8 { off += 1 } }
            return n == 0 ? 1 : Double(off) / Double(n)
        }.min()!
    }
    /// a의 ra에 적힌 것이 b의 rb에 얼마나 남아 있는지(0~1)와 남은 곳의 왼쪽과 오른쪽. 화면이 고르게 어두워지거나 흐려진 것은 남은 것으로 본다. 남은 것이 없으면 nil.
    static func rest(_ a: Sheet, _ ra: CGRect, _ b: Sheet, _ rb: CGRect) -> (share: Double, span: ClosedRange<Double>)? {
        guard a.h == b.h, a.h > 0 else { return nil }
        let all = cells(ra, a.h), by = Int(((rb.minY - ra.minY) * Double(a.h)).rounded())
        guard let x0 = all.first?.x, let x1 = all.last?.x, let y0 = all.first?.y, let y1 = all.last?.y else { return nil }
        let tries = (-1...1).map { d -> (n: Int, kept: [Int]) in
            var n = 0, kept: [Int] = []
            for x in x0...x1 {
                var u: [Double] = [], v: [Double] = [], off = 0
                for y in y0...y1 { let i = (y - a.top) * cols + x, j = (y + by + d - b.top) * cols + x; guard i >= 0, i < a.v.count, j >= 0, j < b.v.count else { continue }; let p = Double(a.v[i]), q = Double(b.v[j]); u.append(p); v.append(q); if abs(p - q) > 8 { off += 1 } }
                // 비쳐 보이는 바탕의 완만한 명암은 글자가 아니다. 기울기를 빼고 획만 본다.
                let flat = level(u[...])
                // 글자가 없는 칸은 무엇으로 덮여도 알 수 없다.
                guard let lo = flat.min(), let hi = flat.max(), hi - lo > 10 else { continue }
                n += 1
                // 바탕만 비슷한 것은 글이 남은 것이 아니다. 획이 지나는 데가 반은 그대로여야 한다.
                let paper = u.sorted()[u.count / 2], ink = u.indices.filter { abs(u[$0] - paper) > 8 }, lost = ink.count { abs(u[$0] - v[$0]) > 8 }
                // 반만 덮였으면 덮인 쪽의 명암이 섞이지 않게 견주는 데마다 따로 뺀다.
                func same(_ r: Range<Int>) -> Bool { alike(level(u[r])[...], level(v[r])[...]) }
                // 글자가 지나지 않는 반쪽은 바탕의 명암끼리 비슷할 뿐이다.
                func inked(_ n: Int) -> Bool { n > 1 && n * 3 >= ink.count }
                let half = u.count / 2
                // 위나 아래만 덮여도 나머지 반으로 글자를 짐작할 수 있다.
                if off * 10 < u.count * 3 && lost * 2 <= ink.count || same(0..<u.count) || half > 5 && (inked(ink.count { $0 < half }) && same(0..<half) || inked(ink.count { $0 >= u.count - half }) && same(u.count - half..<u.count)) { kept.append(x) }
            }
            return (n, kept)
        }
        guard let best = tries.max(by: { $0.kept.count < $1.kept.count }), let l = best.kept.first, let r = best.kept.last else { return nil }
        // 칸 하나에 걸쳐 덮인 것까지 가리도록 한 칸씩 넓힌다.
        return (Double(best.kept.count) / Double(best.n), max(rb.minX, Double(l - 1) / Double(cols))...min(rb.maxX, Double(r + 2) / Double(cols)))
    }
    /// 위에서 아래로 고르게 밝아지거나 어두워지는 만큼을 뺀 것.
    private static func level(_ part: ArraySlice<Double>) -> [Double] {
        let u = Array(part)
        let n = Double(u.count), c = (n - 1) / 2, all = n * (n * n - 1) / 12
        guard all > 0 else { return u }
        let k = u.indices.reduce(0) { $0 + (Double($1) - c) * u[$1] } / all
        return u.indices.map { u[$0] - k * (Double($0) - c) }
    }
    /// 같은 글이 놓여 있는 몫. 어두워진 것도, 어두웠다가 밝아진 것도 같은 것으로 본다.
    /// 스크롤은 한 줄보다 잘게도 움직여 글자의 위아래가 달리 번진다. 그래서 조금씩 밀어 보며 가장 잘 맞는 데서 견준다.
    /// 머리글처럼 내용이 잘리는 곳의 바깥(ea와 eb의 밖)은 견주지 않는다.
    /// need에 못 미치면 0으로 보고 일찍 그만둔다. off는 가장 잘 맞은 자리가 rb에서 아래로 떨어진 만큼(0~1)이다.
    static func like(_ a: Sheet, _ ra: CGRect, _ ea: ClosedRange<Double>, _ b: Sheet, _ rb: CGRect, _ eb: ClosedRange<Double>, need: Double) -> (share: Double, off: Double) {
        guard a.h == b.h, a.h > 0 else { return (0, 0) }
        let h = Double(a.h), by = (rb.minY - ra.minY) * h, y0 = max(0, Int(ra.minY * h)), y1 = min(a.h - 1, Int((ra.maxY * h).rounded(.up)) - 1)
        let x0 = max(0, Int(ra.minX * Double(cols))), x1 = min(cols - 1, Int((ra.maxX * Double(cols)).rounded(.up)) - 1)
        guard x1 >= x0, y1 > y0 else { return (0, 0) }
        let spare = Int(Double(x1 - x0 + 1) * (1 - need) + 1e-9); var u: [Double] = [], v: [Double] = []
        func rows(_ e: ClosedRange<Double>) -> ClosedRange<Int> { let lo = max(0, Int((e.lowerBound * h).rounded(.up))); return lo...max(lo, min(a.h, Int(e.upperBound * h)) - 1) }
        let ia = rows(ea), ib = rows(eb), least = max(3, (y1 - y0 + 1) / 4)
        func at(_ s: Sheet, _ x: Int, _ y: Int, _ e: ClosedRange<Int>) -> Double? { let i = (y - s.top) * cols + x; return e.contains(y) && y >= s.top && i >= 0 && i < s.v.count ? Double(s.v[i]) : nil }
        func share(_ d: Double) -> Double {
            let low = Int((by + d).rounded(.down)), part = by + d - Double(low); var all = 0, kept = 0
            for x in x0...x1 {
                u.removeAll(keepingCapacity: true); v.removeAll(keepingCapacity: true)
                for y in y0...y1 { if let p = at(a, x, y, ia), let q = at(b, x, y + low, ib), let r = at(b, x, y + low + 1, ib) { u.append(p); v.append(q + (r - q) * part) } }
                guard u.count >= least, let lo = u.min(), let hi = u.max(), let l = v.min(), let g = v.max(), max(hi - lo, g - l) > 10 else { continue }
                all += 1
                // 밝기의 폭이 여섯 배 넘게 다르면 다른 것이다.
                if zip(u, v).count(where: { abs($0 - $1) > 8 }) * 10 < u.count * 3 || alike(u[...], v[...]) || alike(v[...], u[...]) { kept += 1 } else if all - kept > spare { return 0 }
            }
            return all > 2 ? Double(kept) / Double(all) : 0
        }
        // 글자 상자는 때마다 글자 크기의 몇 할쯤 어긋난다. 줄 단위로 넓게 훑고, 가장 잘 맞는 곳의 둘레를 잘게 본다.
        var most = 0.0, best = 0.0
        func test(_ d: Double) -> Bool { let s = share(d); if s > most { (most, best) = (s, d) }; return most > 0.97 }
        let base = by.rounded() - by, far = max(3, Int((ra.height * h * 0.35).rounded(.up)))
        for n in 0...(far * 2) where test(base + Double((n + 1) / 2) * (n % 2 == 0 ? 1 : -1)) { return (most, best / h) }
        let mid = best
        for d in [-0.25, 0.25, -0.5, 0.5, -0.75, 0.75] where test(mid + d) { return (most, best / h) }
        return (most, best / h)
    }
    /// 줄 r에서 a가 b로 서서히 바뀌었으면 사이의 화면마다 b가 섞인 몫(0~1). 그때 사이의 화면은 모두 둘을 섞은 것이다. 옆으로 밀려 나간 것은 그렇지 않아 nil이다.
    static func melts(_ a: Sheet, _ b: Sheet, _ mid: [Sheet], _ r: CGRect) -> [Double]? {
        guard !mid.isEmpty, a.h > 0, a.h == b.h, a.top == 0, b.top == 0 else { return nil }
        let at = cells(CGRect(x: 0, y: r.minY, width: 1, height: r.height), a.h).map { $0.y * cols + $0.x }, by = at.map { Double(b.v[$0]) - Double(a.v[$0]) }, all = by.reduce(0) { $0 + $1 * $1 }
        guard all > 0 else { return nil }
        var out: [Double] = []
        for m in mid {
            guard m.h == a.h, m.top == 0 else { return nil }
            let d = at.map { Double(m.v[$0]) - Double(a.v[$0]) }, k = max(0, min(1, zip(d, by).reduce(0) { $0 + $1.0 * $1.1 } / all))
            guard zip(d, by).count(where: { abs($0 - $1 * k) > 10 }) * 50 <= at.count else { return nil }
            out.append(k)
        }
        return out
    }
    /// 밝기만 고르게 달라진 같은 무늬인지.
    private static func alike(_ u: ArraySlice<Double>, _ v: ArraySlice<Double>) -> Bool {
        let n = Double(u.count), a = u.reduce(0, +) / n, b = v.reduce(0, +) / n
        var uu = 0.0, vv = 0.0, uv = 0.0
        for (p, q) in zip(u, v) { uu += (p - a) * (p - a); vv += (q - b) * (q - b); uv += (p - a) * (q - b) }
        guard uu > n * 9, vv > n * 4 else { return false }
        return uv / (uu * vv).squareRoot() > 0.975 && uv / uu > 0.15 && uv / uu < 1.5
    }
}
