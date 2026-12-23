import CoreGraphics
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
            try? VNImageRequestHandler(cgImage: image).perform([request])
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let read: [(words: [CGRect], texts: [String])] = (request.results ?? []).compactMap { seen in
                guard let best = seen.topCandidates(1).first else { return nil }
                let words: [(rect: CGRect, text: String)] = best.string.split(separator: " ").compactMap { word in
                    guard let b = try? best.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox else { return nil }
                    return (CGRect(x: b.minX * w, y: b.minY * h, width: b.width * w, height: b.height * h), String(word))
                }
                return words.isEmpty ? nil : (fit(words.map(\.rect), in: image), words.map(\.text))
            }
            return TextLines(lines: read.map(\.words), texts: read.map(\.texts))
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
        part(&result, from: area, low, high, empty, inked)
        return result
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
