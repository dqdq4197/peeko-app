import AppKit
import CoreText

/// 고쳐 쓰는 글자의 원래 자리를 덮는 바탕 조각. 내용은 바뀌지 않는다.
final class Patch: Equatable {
    let rect: CGRect, image: CGImage
    /// 원본을 기울인 뒤 함께 기운 각도(도).
    let tilt: CGFloat
    private(set) lazy var png = Project.png(image)
    init(rect: CGRect, image: CGImage, tilt: CGFloat = 0) { self.rect = rect; self.image = image; self.tilt = tilt }
    static func == (a: Patch, b: Patch) -> Bool { a === b || a.rect == b.rect && a.tilt == b.tilt && a.png == b.png }
}

/// 이미지에서 읽은, 한 번에 고칠 글 한 토막. 같은 줄이라도 멀리 떨어진 글은 따로 본다.
struct Phrase: Equatable {
    var rect: CGRect
    var words: [String]
    /// 가리킨 낱말.
    var chosen: Int
    var text: String { words.joined(separator: " ") }
    /// 가리킨 낱말의 글자 범위.
    var range: NSRange {
        let before = words[..<chosen].reduce(0) { $0 + ($1 as NSString).length + 1 }
        return NSRange(location: before, length: (words[chosen] as NSString).length)
    }
}

extension TextLines {
    /// 표의 칸이나 아이콘 옆 글을 한 문장으로 잇지 않게, 글자 높이보다 넓은 빈틈에서 나눈다.
    func phrase(at p: CGPoint) -> Phrase? {
        for i in lines.indices where texts.indices.contains(i) && texts[i].count == lines[i].count {
            let words = lines[i], tall = words.last?.height ?? 0
            var from = 0
            for n in words.indices where n == words.count - 1 || words[n + 1].minX - words[n].maxX > tall * 1.2 || words[n].height > words[n + 1].height * 1.35 {
                let box = words[from...n].dropFirst().reduce(words[from]) { $0.union($1) }
                // 글자가 하나도 없으면 아이콘을 잘못 읽은 것이다.
                if box.insetBy(dx: -tall * 0.25, dy: -tall * 0.2).contains(p), texts[i][from...n].joined().contains(where: { $0.isLetter || $0.isNumber }) {
                    func gap(_ r: CGRect) -> CGFloat { max(r.minX - p.x, p.x - r.maxX, 0) }
                    return Phrase(rect: box, words: Array(texts[i][from...n]), chosen: (from...n).min { gap(words[$0]) < gap(words[$1]) }! - from)
                }
                from = n + 1
            }
        }
        return nil
    }
}

/// 이미지 속 글자의 바탕을 되살리고, 비슷한 크기와 굵기와 색의 글로 바꿀 준비를 한다.
enum Rewrite {
    /// 글자 둘레의 화소. 위에서부터 한 줄씩, 화소마다 네 값.
    private struct Pixels {
        let area: CGRect, w: Int, h: Int, space: CGColorSpace
        var data: [UInt8]
    }

    /// area를 잘라 낸 이미지는 cut이 준다. 바탕과 구별되는 글자가 없으면 nil.
    static func mark(_ phrase: Phrase, in paper: CGRect, cut: (CGRect) -> CGImage?) -> Mark? {
        let tall = phrase.rect.height, tight = phrase.rect.integral
        let area = tight.insetBy(dx: -max(4, tall * 0.3), dy: -max(4, tall * 0.3)).integral.intersection(paper)
        guard area.width >= 6, area.height >= 6, area.width * area.height < 20_000_000, let image = cut(area), let px = read(image, area) else { return nil }
        let limit = max(2, Int(tall * 0.22))
        // 화소 배열 안에서의 자리. 위가 0이다.
        var l = Int(tight.minX - area.minX), r = min(px.w, Int(tight.maxX - area.minX)), t = Int(area.maxY - tight.maxY), b = min(px.h, Int(area.maxY - tight.minY))
        l = max(0, l); t = max(0, t)
        guard r - l > 1, b - t > 1 else { return nil }

        // 바탕을 매끄러운 색으로 볼 수 있으면 글자가 끝나는 곳까지 덮는 자리를 넓힌다.
        let smooth = fit(px, l, r, t, b)
        if let smooth {
            let off = apart(px, smooth), most = peak(off, px.w, l, r, t, b), line = max(16, most * 0.12)
            func row(_ y: Int) -> Bool { (l..<r).contains { off[y * px.w + $0] > line } }
            func column(_ x: Int) -> Bool { (t..<b).contains { off[$0 * px.w + x] > line } }
            let (l0, r0, t0, b0) = (l, r, t, b)
            while l > 1, l0 - l < limit, column(l - 1) { l -= 1 }
            while r < px.w - 1, r - r0 < limit, column(r) { r += 1 }
            while t > 1, t0 - t < limit, row(t - 1) { t -= 1 }
            while b < px.h - 1, b - b0 < limit, row(b) { b += 1 }
        }
        // 글자 가장자리의 옅은 화소까지 덮는다.
        let margin = smooth == nil ? max(2, limit / 2) : 1
        l = max(0, l - margin); r = min(px.w, r + margin); t = max(0, t - margin); b = min(px.h, b + margin)
        let ground = smooth ?? across(px, l, r, t, b)

        let off = apart(px, ground), most = peak(off, px.w, l, r, t, b)
        guard most > 20, let ink = ink(px, off, most, l, r, t, b) else { return nil }
        // 글자가 실제로 칠해진 자리와 칠해진 양
        var x0 = r, x1 = l, y0 = b, y1 = t, painted = [Float]()
        painted.reserveCapacity((r - l) * (b - t))
        for y in t..<b { for x in l..<r {
            let v = off[y * px.w + x] / most
            painted.append(Float(min(1, v)))
            if v > 0.35 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) }
        } }
        guard x1 > x0, y1 > y0, let cover = cover(px, ground, l, r, t, b) else { return nil }
        let seen = CGRect(x: area.minX + CGFloat(x0), y: area.maxY - CGFloat(y1), width: CGFloat(x1 - x0), height: CGFloat(y1 - y0))
        let own = CGRect(x: area.minX + CGFloat(l), y: area.maxY - CGFloat(b), width: CGFloat(r - l), height: CGFloat(b - t))
        let face = match(phrase.text, seen.offsetBy(dx: -own.minX, dy: -own.minY), Seen(w: r - l, h: b - t, ink: painted))

        var m = Mark(tool: .text, start: .zero, end: .zero, color: ink, width: face.size / 6)
        m.text = phrase.text; m.font = face.kind; m.heft = face.heft
        m.start = CGPoint(x: own.minX + face.at.x, y: own.minY + face.at.y)
        m.end = m.start
        m.patch = Patch(rect: own, image: cover)
        return m
    }

    private static func read(_ image: CGImage, _ area: CGRect) -> Pixels? {
        let w = Int(area.width), h = Int(area.height)
        // 덮은 자리가 티 나지 않게 이미지와 같은 색 공간에서 셈한다.
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let done = data.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .none
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return done ? Pixels(area: area, w: w, h: h, space: space, data: data) : nil
    }

    // MARK: 바탕

    /// 단색이나 부드럽게 변하는 바탕이면 그 색을 되살린다. 글자는 적은 쪽이라 멀리 벗어난 화소를 빼며 맞춘다.
    private static func fit(_ px: Pixels, _ l: Int, _ r: Int, _ t: Int, _ b: Int) -> [Float]? {
        var spots: [Int] = []
        let step = max(1, Int((Double((r - l) * (b - t)) / 12_000).squareRoot()))
        for y in stride(from: t, to: b, by: step) { for x in stride(from: l, to: r, by: step) { spots.append(y * px.w + x) } }
        guard spots.count > 12 else { return nil }
        // 거의 한 색이면 정확히 그 색을 쓴다.
        var counts: [UInt32: Int] = [:]
        for i in spots { counts[px.data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) }, default: 0] += 1 }
        if let top = counts.max(by: { $0.value < $1.value }), top.value * 100 > spots.count * 45 {
            let c = withUnsafeBytes(of: top.key) { $0.map(Float.init) }
            return (0..<px.w * px.h * 4).map { c[$0 & 3] }
        }
        func basis(_ i: Int) -> [Double] {
            let x = Double(i % px.w) / Double(px.w) * 2 - 1, y = Double(i / px.w) / Double(px.h) * 2 - 1
            return [1, x, y, x * x, y * y]
        }
        let terms = spots.map(basis)
        var kept = Array(spots.indices), k = [[Double]](repeating: [Double](repeating: 0, count: 5), count: 4)
        for c in 0..<4 { let v = spots.map { px.data[$0 * 4 + c] }.sorted(); k[c][0] = Double(v[v.count / 2]) }
        func miss(_ n: Int) -> Double {
            var worst = 0.0
            for c in 0..<4 { var v = 0.0; for j in 0..<5 { v += k[c][j] * terms[n][j] }; worst = max(worst, abs(v - Double(px.data[spots[n] * 4 + c]))) }
            return worst
        }
        for turn in 0..<10 {
            let d = spots.indices.map(miss), near = max(6, d.sorted()[d.count / 2] * 2)
            kept = spots.indices.filter { d[$0] <= near }
            guard kept.count > 12 else { return nil }
            let size = turn < 4 ? 3 : 5
            for c in 0..<4 {
                guard let s = solve(size, kept.map { terms[$0] }, kept.map { Double(px.data[spots[$0] * 4 + c]) }) else { return nil }
                k[c] = s + [Double](repeating: 0, count: 5 - size)
            }
        }
        // 사진처럼 거친 바탕은 이 방법으로 되살릴 수 없다.
        let d = spots.indices.map(miss), good = d.filter { $0 <= 7 }
        guard good.count * 2 > d.count else { return nil }
        var out = [Float](repeating: 0, count: px.w * px.h * 4)
        for i in 0..<px.w * px.h { let u = basis(i); for c in 0..<4 { var v = 0.0; for j in 0..<5 { v += k[c][j] * u[j] }; out[i * 4 + c] = Float(min(255, max(0, v))) } }
        return out
    }
    /// 최소제곱.
    private static func solve(_ n: Int, _ rows: [[Double]], _ values: [Double]) -> [Double]? {
        var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (row, v) in zip(rows, values) { for i in 0..<n { for j in 0..<n { a[i][j] += row[i] * row[j] }; a[i][n] += row[i] * v } }
        for i in 0..<n { a[i][i] += 1e-6 * Double(rows.count) }
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(a[$0][i]) < abs(a[$1][i]) }), abs(a[p][i]) > 1e-9 else { return nil }
            a.swapAt(i, p)
            for j in 0..<n where j != i { let f = a[j][i] / a[i][i]; for c in i...n { a[j][c] -= f * a[i][c] } }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }
    /// 거친 바탕은 덮을 자리의 네 변에서 안쪽으로 색을 이어 채운다.
    private static func across(_ px: Pixels, _ l: Int, _ r: Int, _ t: Int, _ b: Int) -> [Float] {
        var out = px.data.map(Float.init)
        let w = r - l, h = b - t, reach = max(2, h / 6)
        func at(_ x: Int, _ y: Int, _ c: Int) -> Float { Float(px.data[(min(px.h - 1, max(0, y)) * px.w + min(px.w - 1, max(0, x))) * 4 + c]) }
        for c in 0..<4 {
            // 가장자리에 닿은 다른 글자나 점에 끌려가지 않게 이웃의 가운뎃값을 쓴다.
            func side(_ n: Int, _ pick: (Int) -> Float) -> [Float] { (0..<n).map { i in let v = (max(0, i - reach)...min(n - 1, i + reach)).map(pick).sorted(); return v[v.count / 2] } }
            let top = side(w) { at(l + $0, t - 1, c) }, low = side(w) { at(l + $0, b, c) }, left = side(h) { at(l - 1, t + $0, c) }, right = side(h) { at(r, t + $0, c) }
            let tl = (top[0] + left[0]) / 2, tr = (top[w - 1] + right[0]) / 2, bl = (low[0] + left[h - 1]) / 2, br = (low[w - 1] + right[h - 1]) / 2
            for y in 0..<h { let v = (Float(y) + 0.5) / Float(h)
                for x in 0..<w { let u = (Float(x) + 0.5) / Float(w)
                    let upright: Float = (1 - v) * top[x] + v * low[x], level: Float = (1 - u) * left[y] + u * right[y]
                    let above: Float = (1 - u) * tl + u * tr, below: Float = (1 - u) * bl + u * br
                    let edges = upright + level, corners = (1 - v) * above + v * below
                    out[((t + y) * px.w + l + x) * 4 + c] = min(255, max(0, edges - corners))
                } }
        }
        return out
    }
    private static func cover(_ px: Pixels, _ ground: [Float], _ l: Int, _ r: Int, _ t: Int, _ b: Int) -> CGImage? {
        let w = r - l, h = b - t
        var data = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let from = ((t + y) * px.w + l + x) * 4, to = (y * w + x) * 4, alpha = ground[from + 3].rounded()
            for c in 0..<4 { data[to + c] = UInt8(min(ground[from + c].rounded(), alpha)) }
        } }
        guard let p = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: px.space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: 글자

    /// 화소마다 바탕에서 벗어난 정도.
    private static func apart(_ px: Pixels, _ ground: [Float]) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: px.w * px.h)
        for i in out.indices {
            var worst: Float = 0
            for c in 0..<3 { worst = max(worst, abs(Float(px.data[i * 4 + c]) - ground[i * 4 + c])) }
            out[i] = CGFloat(worst)
        }
        return out
    }
    /// 글자 한가운데가 벗어난 정도. 튀는 화소 몇 개에 끌려가지 않게 한다.
    private static func peak(_ off: [CGFloat], _ w: Int, _ l: Int, _ r: Int, _ t: Int, _ b: Int) -> CGFloat {
        let all = (t..<b).flatMap { y in (l..<r).map { off[y * w + $0] } }.sorted()
        return all[max(0, min(all.count - 1, all.count * 98 / 100))]
    }
    private static func ink(_ px: Pixels, _ off: [CGFloat], _ most: CGFloat, _ l: Int, _ r: Int, _ t: Int, _ b: Int) -> CGColor? {
        var core: [Int] = []
        for y in t..<b { for x in l..<r { let i = y * px.w + x; if off[i] >= most * 0.88, px.data[i * 4 + 3] > 200 { core.append(i) } } }
        guard !core.isEmpty else { return nil }
        let c = (0..<3).map { n -> CGFloat in let v = core.map { px.data[$0 * 4 + n] }.sorted(); return CGFloat(v[v.count / 2]) / 255 }
        return CGColor(colorSpace: px.space, components: c + [1])?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .relativeColorimetric, options: nil)
    }
    private static func line(_ text: String, _ font: NSFont) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, Mark.inkFromContext: true])) }
    /// 기준선 시작점에서 잰, 글자가 칠해지는 자리.
    static func glyphs(_ text: String, _ font: NSFont) -> CGRect { CTLineGetBoundsWithOptions(line(text, font), .useGlyphPathBounds) }

    /// 덮을 자리에서 본, 화소마다 칠해진 정도(0~1).
    private struct Seen { let w: Int, h: Int, ink: [Float] }
    /// 너비와 높이로 크기를 어림한 뒤, 실제로 그려 겹쳐 보고 가장 비슷한 서체와 크기와 굵기와 자리를 고른다. box는 글자가 칠해진 자리.
    private static func match(_ text: String, _ box: CGRect, _ seen: Seen) -> (kind: Int, heft: CGFloat, size: CGFloat, at: CGPoint) {
        func sized(_ kind: Int, _ heft: CGFloat) -> (size: CGFloat, gap: CGFloat) {
            // 작은 글자는 자간이 달라 크기를 바꿔 가며 다시 잰다.
            var wide = box.height, tall = box.height
            for _ in 0..<4 {
                let a = glyphs(text, Mark.font(kind, wide, heft)), b = glyphs(text, Mark.font(kind, tall, heft))
                guard a.width > 0, b.height > 0 else { return (box.height, 1) }
                wide = min(1000, max(4, wide * box.width / a.width)); tall = min(1000, max(4, tall * box.height / b.height))
            }
            let gap = abs(log(wide / tall))
            // 서체가 달라 너비가 많이 어긋나면 높이를 따른다.
            return (gap < 0.16 ? wide : tall, gap)
        }
        let regular = NSFont.Weight.regular.rawValue
        let plain = sized(0, regular), fixed = sized(2, regular), kind = text.count >= 4 && fixed.gap + 0.06 < plain.gap ? 2 : 0
        let total = max(1, seen.ink.reduce(0, +))
        var best = (heft: regular, size: plain.size, at: box.origin), least = CGFloat.infinity
        func attempt(_ heft: CGFloat, _ size: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
            let f = Mark.font(kind, size, heft), g = glyphs(text, f), at = CGPoint(x: box.minX - g.minX + dx, y: box.minY - g.minY + dy)
            guard let d = drawn(text, f, at, seen.w, seen.h) else { return }
            var miss: Float = 0, sum: Float = 0
            for i in seen.ink.indices { let v = Float(d[i]) / 255; miss += abs(v - seen.ink[i]); sum += v }
            // 서체가 다르면 겹쳐 본 차이가 늘 크므로 칠해진 양도 함께 본다.
            let score = CGFloat(miss / total + abs(log(max(0.01, sum / total))))
            if score < least { least = score; best = (heft, size, at) }
        }
        for w in [NSFont.Weight.regular, .medium, .semibold, .bold] {
            let s = sized(kind, w.rawValue).size
            for k in [0.985, 1, 1.015] { attempt(w.rawValue, s * k, 0, 0) }
        }
        let rough = best
        for k in [0.99, 0.995, 1, 1.005, 1.01] { for dx in [-0.5, 0, 0.5] { for dy in [-0.5, 0, 0.5] { attempt(rough.heft, rough.size * k, dx, dy) } } }
        return (kind, best.heft, best.size, best.at)
    }
    private static func drawn(_ text: String, _ font: NSFont, _ at: CGPoint, _ w: Int, _ h: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: w * h)
        let done = data.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: 0) else { return false }
            c.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!, components: [1, 1])!)
            c.textPosition = at
            CTLineDraw(line(text, font), c)
            return true
        }
        return done ? data : nil
    }
}

extension Editor {
    /// 여기서 고칠 수 있는 글. 이미 고쳤거나 가린 글은 원래 내용이 다시 드러나지 않게 뺀다.
    func phrase(at p: CGPoint) -> Phrase? {
        guard renderer.contentRect(drawing).contains(p), let found = textLines?.phrase(at: p),
              !drawing.marks.contains(where: { $0.patch?.rect.intersects(found.rect) ?? false || $0.tool == .pixelate && $0.rect.intersects(found.rect) }) else { return nil }
        return found
    }
    /// 이미지 속 글을 고칠 수 있는 글로 바꾼 표시.
    func rewritten(_ phrase: Phrase) -> Mark? {
        let d = drawing.untoned, plain = renderer.paperKey(d).isEmpty, base = renderer.base
        return Rewrite.mark(phrase, in: renderer.paper(d)) { r in
            plain ? base.cropping(to: CGRect(x: r.minX, y: CGFloat(base.height) - r.maxY, width: r.width, height: r.height)) : renderer.paperImage(d, r, Int(r.width), Int(r.height))
        }
    }
}
