import AppKit
import Vision

/// 이미지에서 찾은 글자의 자리. 형광펜이 글자 줄에 맞춰 붙는 데 쓴다.
struct TextLines {
    /// 줄마다 왼쪽부터의 낱말 상자. 이미지 좌표(왼쪽 아래 원점).
    var lines: [[CGRect]]
    /// 같은 자리의 낱말. 고쳐 쓸 때만 쓴다.
    var texts: [[String]] = []

    static func find(in image: CGImage) async -> TextLines {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ko-KR", "en-US", "ja-JP", "zh-Hans"]
            request.usesLanguageCorrection = false
            try? await TextReader.perform([request], on: image)
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let read: [(words: [CGRect], texts: [String])] = (request.results ?? []).compactMap { seen in
                guard let best = seen.topCandidates(1).first else { return nil }
                let words: [(rect: CGRect, text: String)] = best.string.split(separator: " ").compactMap { word in
                    guard let b = try? best.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox else { return nil }
                    return (CGRect(x: b.minX * w, y: b.minY * h, width: b.width * w, height: b.height * h), String(word))
                }
                guard !words.isEmpty else { return nil }
                let boxes = fit(words.map(\.rect), in: image), texts = words.map(\.text)
                if let rest = afterIcon(boxes, texts, in: image) { return (rest, Array(texts.dropFirst())) }
                // 아이콘을 글자로 잘못 읽은 것은 글을 비워 고칠 수 없게 한다.
                return (boxes, words.count == 1 && !plausible(texts[0], boxes[0]) ? [""] : texts)
            }
            return TextLines(lines: read.map(\.words), texts: unlone(read, in: image))
        }.value
    }

    /// 인식 결과의 낱말 상자는 글자 하나쯤 어긋난다. 실제로 칠해진 화소를 보고 낱말 사이의 빈틈과 줄의 위아래에 맞춘다.
    static func fit(_ words: [CGRect], in image: CGImage) -> [CGRect] {
        let whole = words.dropFirst().reduce(words[0]) { $0.union($1) }, h = whole.height
        let area = whole.insetBy(dx: -h * 0.8, dy: -h * 0.4).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let w = Int(area.width), rows = Int(area.height)
        guard w > 4, rows > 4, let c = CGContext(data: nil, width: w, height: rows, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return words }
        c.draw(image, in: CGRect(x: -area.minX, y: -area.minY, width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return words }
        // 가장 흔한 밝기를 바탕으로 본다.
        var counts = [Int](repeating: 0, count: 256)
        for i in 0..<w * rows { counts[Int(data[i])] += 1 }
        let paper = counts.indices.max { counts[$0] < counts[$1] }!
        func inked(_ x: Int, _ y: Int) -> Bool { abs(Int(data[(rows - 1 - y) * w + x]) - paper) > 40 }
        var result = words

        // 위아래: 가운데에서 시작해 빈 줄을 만날 때까지
        let from = max(0, Int(whole.minX - area.minX)), to = min(w, Int(whole.maxX - area.minX))
        guard from < to else { return words }
        let middle = min(rows - 1, max(0, Int(whole.midY - area.minY)))
        func full(_ y: Int) -> Bool { (from..<to).contains { inked($0, y) } }
        var low = middle, high = middle
        while low > 0, full(low - 1) { low -= 1 }
        while high < rows - 1, full(high + 1) { high += 1 }
        let tall = CGFloat(high - low + 1)
        guard tall > h * 0.4, tall < h * 1.6 else { return words }
        for i in result.indices { result[i].origin.y = area.minY + CGFloat(low); result[i].size.height = tall }

        // 좌우: 이웃한 낱말 사이에서 가장 넓은 빈틈
        let empty = (0..<w).map { x in !(low...high).contains { inked(x, $0) } }
        func gap(_ a: CGFloat, _ b: CGFloat) -> (CGFloat, CGFloat)? {
            let l = max(0, Int(a - area.minX)), r = min(w - 1, Int(b - area.minX))
            guard l < r else { return nil }
            var best = (0, 0), start: Int?
            for x in l...r + 1 {
                if x <= r, empty[x] { start = start ?? x } else if let s = start { if x - s > best.1 - best.0 { best = (s, x) }; start = nil }
            }
            return best.1 > best.0 ? (area.minX + CGFloat(best.0), area.minX + CGFloat(best.1)) : nil
        }
        func set(_ i: Int, _ a: CGFloat, _ b: CGFloat) { if b - a > 1 { result[i].origin.x = a; result[i].size.width = b - a } }
        for i in 0..<words.count - 1 {
            if let g = gap(words[i].maxX - h * 0.6, words[i + 1].minX + h * 0.6) { set(i, result[i].minX, g.0); set(i + 1, g.1, result[i + 1].maxX) }
        }
        // 줄의 양 끝은 칠해진 첫 화소와 마지막 화소
        if let x = (0..<w).first(where: { !empty[$0] && area.minX + CGFloat($0) > words[0].minX - h * 0.5 }) { set(0, area.minX + CGFloat(x), result[0].maxX) }
        let n = words.count - 1
        if let x = (0..<w).last(where: { !empty[$0] && area.minX + CGFloat($0) < words[n].maxX + h * 0.5 }) { set(n, result[n].minX, area.minX + CGFloat(x) + 1) }
        inside(&result, from: area, paper) { Int(data[(rows - 1 - $1) * w + $0]) }
        part(&result, from: area, low, high, empty, inked)
        return result
    }

    /// 숫자나 로마자 한두 자로 읽은 것이 정말 그 글자의 가로세로 비율인지 본다. ⌘ 같은 아이콘은 '88'로 읽히지만 두 자치고는 너무 좁다.
    static func plausible(_ text: String, _ box: CGRect) -> Bool {
        guard text.count <= 2, text.allSatisfy(\.isASCII), box.width > 0, box.height > 0 else { return true }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 100, weight: .medium)]))
        let g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // 'l'이나 '1'처럼 가는 글자는 서체마다 너비가 크게 달라 가리지 않는다.
        guard g.width > g.height * 0.5 else { return true }
        return abs(log(box.width / box.height * g.height / g.width)) < 0.4
    }

    /// 아이콘은 옆 글과 다른 줄로 읽히기도 한다. 홀로 읽힌 한두 자도 바로 오른쪽 글과 견주어, 아이콘이면 글을 비운다.
    static func unlone(_ read: [(words: [CGRect], texts: [String])], in image: CGImage) -> [[String]] {
        read.map { one in
            guard one.words.count == 1, (1...2).contains(one.texts[0].count) else { return one.texts }
            let a = one.words[0]
            let beside = read.filter { r in
                guard let b = r.words.first, r.texts.contains(where: { !$0.isEmpty }) else { return false }
                return b.minX >= a.maxX && b.minX - a.maxX < b.height * 2 && abs(b.midY - a.midY) < b.height * 0.5
            }.min { $0.words[0].minX < $1.words[0].minX }
            guard let beside, afterIcon([a] + beside.words, one.texts + beside.texts, in: image) != nil, likeness(one.texts[0], a, in: image) < 0.6 else { return one.texts }
            return [""]
        }
    }

    /// 그 자리의 그림이 읽은 글자와 얼마나 닮았는지(1이면 똑같다). 큰 숫자 옆의 작은 단위처럼 크기만으로는 아이콘과 가릴 수 없을 때 모양을 본다.
    static func likeness(_ text: String, _ box: CGRect, in image: CGImage) -> Double {
        let n = 20, all = CGRect(x: 0, y: 0, width: n, height: n)
        func field(_ draw: (CGContext) -> Void) -> [Double]? {
            guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
            c.interpolationQuality = .high; draw(c)
            return c.data.map { d in (0..<n * n).map { Double(d.assumingMemoryBound(to: UInt8.self)[$0]) } }
        }
        let r = CGRect(x: box.minX, y: CGFloat(image.height) - box.maxY, width: box.width, height: box.height).integral
        guard r.width > 1, r.height > 1, let part = image.cropping(to: r), let u = field({ $0.draw(part, in: all) }) else { return 1 }
        // 획의 굵기와 삐침이 서체마다 달라 몇 가지로 그려 보고 가장 닮은 것으로 본다.
        let fonts = [NSFont.systemFont(ofSize: 100, weight: .medium)] + ["TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "Georgia", "Menlo-Regular"].compactMap { NSFont(name: $0, size: 100) }
        return fonts.map { font in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])), g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard g.width > 1, g.height > 1, let v = field({ c in
                c.scaleBy(x: CGFloat(n) / g.width, y: CGFloat(n) / g.height); c.textPosition = CGPoint(x: -g.minX, y: -g.minY); CTLineDraw(line, c)
            }) else { return 1 }
            let a = u.reduce(0, +) / Double(u.count), b = v.reduce(0, +) / Double(v.count)
            var uu = 0.0, vv = 0.0, uv = 0.0
            for (p, q) in zip(u, v) { uu += (p - a) * (p - a); vv += (q - b) * (q - b); uv += (p - a) * (q - b) }
            // 밝은 바탕의 어두운 글은 부호만 반대다.
            return uu > 0 && vv > 0 ? abs(uv) / (uu * vv).squareRoot() : 0
        }.max() ?? 1
    }

    /// 줄 맨 앞의 한두 자가 옆에 놓인 아이콘을 잘못 읽은 것이면, 그것을 뺀 나머지 낱말의 상자를 준다. 글이면 nil.
    /// 읽은 글자를 직접 그려 옆 글과의 키 비율과 폭을 견준다. 진짜 번호나 글머리표는 서체가 달라도 비율이 맞고, 아이콘은 대개 더 크거나 폭이 다르다.
    static func afterIcon(_ words: [CGRect], _ texts: [String], in image: CGImage) -> [CGRect]? {
        guard words.count > 1, texts.count == words.count, texts[0].count <= 2 else { return nil }
        let rest = words[2...].reduce(words[1]) { $0.union($1) }, h = rest.height
        // 낱말 사이의 보통 빈칸보다 멀리 떨어진 것만 본다.
        guard h > 6, rest.minX - words[0].maxX > h * 0.4 else { return nil }
        let area = words[0].union(rest).insetBy(dx: -h * 0.8, dy: -h * 0.5).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let w = Int(area.width), rows = Int(area.height)
        guard w > 8, rows > 8, let c = CGContext(data: nil, width: w, height: rows, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        c.draw(image, in: CGRect(x: -area.minX, y: -area.minY, width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var counts = [Int](repeating: 0, count: 256)
        for i in 0..<w * rows { counts[Int(data[i])] += 1 }
        let paper = counts.indices.max { counts[$0] < counts[$1] }!
        func inked(_ x: Int, _ y: Int) -> Bool { abs(Int(data[(rows - 1 - y) * w + x]) - paper) > 40 }
        func blank(_ x: Int) -> Bool { !(0..<rows).contains { inked(x, $0) } }
        /// a..<b에서 가운데부터 이어진, 칠해진 가로줄. 획 사이의 얇은 빈틈은 건너뛴다.
        func rise(_ a: Int, _ b: Int) -> (low: Int, high: Int)? {
            func full(_ y: Int) -> Bool { y >= 0 && y < rows && (a..<b).contains { inked($0, y) } }
            let mid = Int(rest.midY - area.minY), skip = max(1, Int(h * 0.15))
            guard a < b, let m = (0..<rows / 2).lazy.flatMap({ [mid - $0, mid + $0] }).first(where: full) else { return nil }
            var low = m, high = m
            while let n = (1...skip).first(where: { full(low - $0) }) { low -= n }
            while let n = (1...skip).first(where: { full(high + $0) }) { high += n }
            return (low, high + 1)
        }
        let from = Int(rest.minX - area.minX), to = min(w, Int(rest.maxX - area.minX))
        var l = max(0, Int(words[0].minX - area.minX)), r = min(from, Int(words[0].maxX - area.minX))
        while l < r, blank(l) { l += 1 }
        while r > l, blank(r - 1) { r -= 1 }
        // 상자에는 아이콘의 일부만 걸리기도 한다.
        while l > 0, !blank(l - 1) { l -= 1 }
        while r < from, !blank(r) { r += 1 }
        guard r - l > 2, let head = rise(l, r), let body = rise(from, to), head.high - head.low > 1, body.high - body.low > 4 else { return nil }
        func glyphs(_ s: String) -> CGRect {
            CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 100, weight: .medium)])), .useGlyphPathBounds)
        }
        let g = glyphs(texts[0]), o = glyphs(texts[1...].joined(separator: " "))
        guard g.width > 1, g.height > 1, o.height > 1 else { return nil }
        let share = CGFloat(head.high - head.low) / CGFloat(body.high - body.low)
        let tall = log(share * o.height / g.height), wide = log(CGFloat(r - l) / CGFloat(head.high - head.low) * g.height / g.width)
        // 점이나 줄 같은 글머리표는 서체마다 크기가 달라, 옆 글만큼 클 때만 아이콘으로 본다.
        guard share > 0.8 && tall > 0.22 || texts[0].contains(where: { $0.isLetter || $0.isNumber }) && abs(wide) > 0.55 else { return nil }
        return words.dropFirst().map { CGRect(x: $0.minX, y: area.minY + CGFloat(body.low), width: $0.width, height: CGFloat(body.high - body.low)) }
    }

    /// 배지나 단추처럼 색이 칠해진 조각을 글자로 쟀으면, 그 안에서 글자의 자리를 다시 찾는다.
    private static func inside(_ words: inout [CGRect], from area: CGRect, _ paper: Int, _ value: (Int, Int) -> Int) {
        let box = words.dropFirst().reduce(words[0]) { $0.union($1) }.offsetBy(dx: -area.minX, dy: -area.minY)
        var l = max(0, Int(box.minX)), b = max(0, Int(box.minY)), r = min(Int(area.width), Int(box.maxX)), t = min(Int(area.height), Int(box.maxY))
        guard r - l > 8, t - b > 8 else { return }
        var filled = 0
        for y in b..<t { for x in l..<r where abs(value(x, y) - paper) > 40 { filled += 1 } }
        guard filled * 100 > (r - l) * (t - b) * 62 else { return }
        // 둥근 모서리를 피해 안쪽만 본다. 위아래로 색이 변하는 조각도 있어 바탕은 가로줄마다 양 끝에서 읽는다.
        let rim = max(1, (t - b) * 16 / 100)
        l += rim; r -= rim; b += rim; t -= rim
        guard r - l > 4, t - b > 4 else { return }
        /// 그 가로줄의 바탕색. 양 끝이 비슷하면 그 색이다. 글자가 끝에 바짝 붙어 서로 다르면, 넓게 깔린 가장 흔한 색이다.
        func ground(_ y: Int) -> Int? {
            let left = value(l, y), right = value(r - 1, y)
            if abs(left - right) < 24 { return (left + right) / 2 }
            var n = [Int](repeating: 0, count: 32), sum = n
            for x in l..<r { let v = value(x, y); n[v / 8] += 1; sum[v / 8] += v }
            let i = n.indices.max { n[$0] < n[$1] }!, g = sum[i] / n[i]
            return (l..<r).filter { abs(value($0, y) - g) <= 12 }.count * 100 >= (r - l) * 45 ? g : nil
        }
        let grounds = (b..<t).map(ground)
        // 가로로 색이 변하는 조각에는 바탕이라 할 색이 없다. 글자가 빽빽한 몇 줄만 믿고 줄이면 글자가 잘린다.
        guard grounds.filter({ $0 != nil }).count * 2 >= grounds.count else { return }
        var x0 = r, x1 = l, y0 = t, y1 = b
        for (y, g) in zip(b..<t, grounds) {
            guard let g else { continue }
            func inked(_ x: Int) -> Bool { abs(value(x, y) - g) > 40 }
            for x in l..<r where inked(x) { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) }
            // 떼어 둔 양옆에도 글자가 있을 수 있다. 끝에서 바탕이 나올 때까지는 모서리 밖의 색이라 건너뛴다.
            if let a = (l - rim..<l).first(where: { !inked($0) }), let x = (a..<l).first(where: inked) { x0 = min(x0, x) }
            if let a = (r..<r + rim).last(where: { !inked($0) }), let x = (r...a).last(where: inked) { x1 = max(x1, x + 1) }
        }
        guard x1 - x0 > 2, y1 - y0 > 4 else { return }
        // 피한 가장자리까지 글자가 이어지면 거기도 글자다.
        if x0 == l { x0 -= rim }; if x1 == r { x1 += rim }; if y0 == b { y0 -= rim }; if y1 == t { y1 += rim }
        let n = words.count - 1, start = area.minX + CGFloat(x0), end = area.minX + CGFloat(x1)
        guard words[0].maxX > start, words[n].minX < end else { return }
        words[0].size.width = words[0].maxX - start; words[0].origin.x = start
        words[n].size.width = end - words[n].minX
        for i in words.indices { words[i].origin.y = area.minY + CGFloat(y0); words[i].size.height = CGFloat(y1 - y0) }
    }

    /// 낱말 안에는 넓은 빈틈이 없다. 있으면 옆의 아이콘이 함께 걸려든 것이라, 아이콘을 떼고 글의 위아래를 다시 잰다.
    private static func part(_ words: inout [CGRect], from area: CGRect, _ low: Int, _ high: Int, _ empty: [Bool], _ inked: (Int, Int) -> Bool) {
        let tall = high - low + 1
        func rise(_ a: Int, _ b: Int) -> (Int, Int)? {
            let rows = (low...high).filter { y in (a..<b).contains { inked($0, y) } }
            return rows.first.map { ($0, rows.last!) }
        }
        func height(_ a: Int, _ b: Int) -> Int { rise(a, b).map { $0.1 - $0.0 + 1 } ?? 0 }
        func span(_ r: CGRect) -> (Int, Int) { (max(0, Int(r.minX - area.minX)), min(empty.count, Int(r.maxX - area.minX))) }
        /// 칠해진 토막들. 아이콘 하나나 글자 몇 개가 한 토막이다.
        func pieces(_ a: Int, _ b: Int) -> [(Int, Int)] {
            var out: [(Int, Int)] = [], start: Int?
            for x in a...max(a, b) { if x < b, !empty[x] { start = start ?? x } else if let s = start { out.append((s, x)); start = nil } }
            return out
        }
        func isIcon(_ icon: (Int, Int), _ gap: Int, _ rest: (Int, Int)) -> Bool {
            // 상자에는 아이콘의 끝만 걸리기도 하므로 바깥까지 이어서 잰다.
            var (l, r) = icon
            while l > 0, !empty[l - 1] { l -= 1 }
            while r < empty.count, !empty[r] { r += 1 }
            guard r - l > tall / 2 || l == 0 || r == empty.count, gap * 10 > tall * 3 else { return false }
            return gap * 2 > tall || height(l, r) * 100 > height(rest.0, rest.1) * 115
        }
        var changed = false
        for i in words.indices {
            let (a, b) = span(words[i]), p = pieces(a, b)
            guard p.count > 1 else { continue }
            var from = a, to = b
            if isIcon(p[0], p[1].0 - p[0].1, (p[1].0, b)) { from = p[1].0 }
            let n = p.count - 1
            if i == words.count - 1, p[n - 1].0 >= from, isIcon(p[n], p[n].0 - p[n - 1].1, (from, p[n - 1].1)) { to = p[n - 1].1 }
            if from != a || to != b, to > from { words[i].origin.x = area.minX + CGFloat(from); words[i].size.width = CGFloat(to - from); changed = true }
        }
        // 첫 낱말이 통째로 아이콘이면 높이를 따로 두어 phrase가 나눌 수 있게 한다.
        var first = 0
        if words.count > 1 {
            let (a, b) = span(words[0]), (c, _) = span(words[1]), (_, d) = span(words[words.count - 1])
            if c < d, pieces(a, b).count == 1, height(a, b) * 10 > height(c, d) * 14, (c - b) * 10 > tall * 3 { first = 1; changed = true }
        }
        guard changed, let r = rise(span(words[first]).0, span(words[words.count - 1]).1) else { return }
        for i in first..<words.count { words[i].origin.y = area.minY + CGFloat(r.0); words[i].size.height = CGFloat(r.1 - r.0 + 1) }
    }

    private func box(_ words: [CGRect]) -> CGRect { words.dropFirst().reduce(words[0]) { $0.union($1) } }
    func line(at p: CGPoint) -> Int? { lines.firstIndex { let b = box($0); return b.insetBy(dx: -b.height * 0.4, dy: -b.height * 0.15).contains(p) } }

    /// 글을 끌어 고르듯 a에서 b까지의 줄마다 상자를 만든다. a가 글자 위가 아니면 nil.
    func select(from a: CGPoint, to b: CGPoint) -> [CGRect]? {
        guard let first = line(at: a) else { return nil }
        let base = box(lines[first])
        // 옆 단의 글은 건너뛰고 같은 단에서만 이어 고른다.
        let column = lines.indices.filter { let r = box(lines[$0]); return r.minX < base.maxX && r.maxX > base.minX }.sorted { box(lines[$0]).midY > box(lines[$1]).midY }
        guard let last = column.min(by: { abs(box(lines[$0]).midY - b.y) < abs(box(lines[$1]).midY - b.y) }),
              let i = column.firstIndex(of: first), let j = column.firstIndex(of: last) else { return nil }
        func word(_ line: Int, _ x: CGFloat) -> Int { lines[line].indices.min { gap(lines[line][$0], x) < gap(lines[line][$1], x) }! }
        func gap(_ r: CGRect, _ x: CGFloat) -> CGFloat { x < r.minX ? r.minX - x : x > r.maxX ? x - r.maxX : 0 }
        let (top, bottom, from, to) = i <= j ? (i, j, a, b) : (j, i, b, a)
        return (top...bottom).map { n in
            let words = lines[column[n]], whole = box(words)
            var low = n == top ? word(column[n], from.x) : 0, high = n == bottom ? word(column[n], to.x) : words.count - 1
            if low > high { swap(&low, &high) }
            let picked = box(Array(words[low...high]))
            return CGRect(x: picked.minX, y: whole.minY, width: picked.width, height: whole.height).insetBy(dx: -whole.height * 0.12, dy: -whole.height * 0.12)
        }
    }
}
