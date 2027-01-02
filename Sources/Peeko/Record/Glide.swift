import AVFoundation

/// 영상 속 화면이 스크롤된 기록. 표시가 내용에 붙어 다니게 하는 데 쓴다.
///
/// 표시마다 따로 쫓지 않고 화면이 밀린 때와 자리를 한 번만 적어 둔다. 표시를 옮기거나 새로 넣어도 다시 읽지 않는다.
struct Glide: Codable, Equatable, Sendable {
    struct Step: Codable, Equatable, Sendable {
        enum Kind: Int, Codable { case move, cut, back }
        /// 새 장면이 나온 때.
        var t: Double, kind: Kind
        /// 내용이 움직인 만큼. 화면 높이가 1이고 아래로 가면 양수다.
        var dy = 0.0
        /// 움직이거나 바뀐 곳(0~1, 왼쪽 위 기준).
        var rect: CGRect
        /// back이면 어느 때 바뀌었던 화면으로 돌아왔는지.
        var from: Double?
    }
    var steps: [Step] = []
    /// 살펴본 동안. 겹치지 않게 차례로 둔다.
    var seen: [ClosedRange<Double>] = []

    /// a부터 b까지에서 아직 보지 않은 동안.
    func gaps(_ a: Double, _ b: Double) -> [ClosedRange<Double>] {
        var at = a, out: [ClosedRange<Double>] = []
        for s in seen where s.upperBound > a && s.lowerBound < b { if s.lowerBound - at > 0.02 { out.append(at...s.lowerBound) }; at = max(at, s.upperBound) }
        if b - at > 0.02 { out.append(at...b) }
        return out
    }
    mutating func add(_ r: ClosedRange<Double>, _ new: [Step]) {
        steps = (steps.filter { $0.t <= r.lowerBound || $0.t > r.upperBound } + new.filter { $0.t > r.lowerBound && $0.t <= r.upperBound }).sorted { $0.t < $1.t }
        seen = (seen + [r]).sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { out, s in
            if let l = out.last, s.lowerBound - l.upperBound < 0.02 { out[out.count - 1] = l.lowerBound...max(l.upperBound, s.upperBound) } else { out.append(s) }
        }
    }

    /// 파일의 r 동안을 읽는다. 비스듬히 돌린 영상은 스크롤이 없는 것으로 본다.
    static func scan(_ url: URL, _ r: ClosedRange<Double>, tell: @Sendable (Double) -> Void = { _ in }) async -> [Step]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let turn = try? await track.load(.preferredTransform) else { return nil }
        guard GlideWatch.squared(turn) else { return [] }
        let range = CMTimeRange(start: CMTime(seconds: max(0, r.lowerBound - 0.05), preferredTimescale: 600_000), end: CMTime(seconds: r.upperBound + 0.05, preferredTimescale: 600_000))
        var watch = GlideWatch()
        do {
            let tape = try await Tape.pictures(asset, track, range)
            while let s = try await tape.next() {
                guard let b = s.imageBuffer else { continue }
                let t = s.presentationTimeStamp.seconds
                if let sheet = autoreleasepool(invoking: { GlideWatch.sheet(b, turn) }) { watch.see(sheet, t) }
                tell(min(1, max(0, (t - r.lowerBound) / max(0.01, r.upperBound - r.lowerBound))))
            }
        } catch { return nil }
        return watch.steps
    }
}

/// 장면을 차례로 보며 얼마나 밀렸는지 셈한다.
struct GlideWatch {
    /// 가로로 나눈 칸의 수. 세로는 화소 줄 그대로다.
    static let cols = 48
    /// 세로 h줄인 화면. 일부만 떼어 낸 것이면 top은 그 첫 줄이다.
    struct Sheet { var h = 0, v: [UInt8] = [], top = 0
        /// r에 걸친 줄만 남긴 것. 자리는 화면에서의 자리 그대로다.
        func part(_ r: CGRect) -> Sheet {
            let a = max(0, Int(r.minY * Double(h)) - 1), b = min(h, Int((r.maxY * Double(h)).rounded(.up)) + 1)
            return b > a ? Sheet(h: h, v: Array(v[a * GlideWatch.cols..<b * GlideWatch.cols]), top: a) : Sheet()
        }
    }
    private(set) var steps: [Glide.Step] = []
    private var old: Sheet?, last = 0
    /// 조금씩 어긋난 것이 쌓이지 않게 다시 맞춰 보는 장면과, 거기서부터 온 만큼.
    private var base: Sheet?, gone = 0.0
    /// 바뀌기 앞의 화면들. 메뉴나 창이 떴다가 닫히면 여기로 돌아온다.
    private var pages: [(t: Double, sheet: Sheet, rect: CGRect)] = []

    mutating func see(_ b: CVPixelBuffer, _ t: Double) { see(Self.sheet(b), t) }
    mutating func see(_ new: Sheet, _ t: Double) {
        guard let a = old, a.h == new.h, new.h > 40 else { old = new; base = new; gone = 0; return }
        let diff = Self.changes(a, new)
        // 커서가 깜빡이거나 글자를 치는 정도.
        guard diff.at.count > new.v.count / 500 else { if !diff.at.isEmpty { old = new }; return }
        defer { old = new }
        if let m = shift(a, new, diff) {
            let whole = refine(new, m.by, m.pane) ?? gone + m.by
            let by = whole - gone
            gone = whole; last = Int(m.by.rounded())
            if abs(gone) > Double(new.h) * 0.3 { base = new; gone = 0 }
            if abs(by) > 0.05 { steps.append(.init(t: t, kind: .move, dy: -by / Double(new.h), rect: m.pane)) }
            return
        }
        last = 0; base = new; gone = 0
        let r = Self.bounds(diff.at, new.h), share = Double(diff.at.count) / max(1, Double(new.v.count) * r.width * r.height)
        guard r.width * r.height > 0.12, share > 0.12 else { return }
        if let i = pages.lastIndex(where: { Self.changes($0.sheet, new).at.count < new.v.count / 100 }) {
            steps.append(.init(t: t, kind: .back, rect: r.union(pages[i].rect), from: pages[i].t)); pages.removeSubrange(i...)
        } else {
            steps.append(.init(t: t, kind: .cut, rect: r)); pages.append((t, a, r)); if pages.count > 5 { pages.removeFirst() }
        }
    }

    static func sheet(_ b: CVPixelBuffer) -> Sheet {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return Sheet() }
        return sheet(p, w, h, row)
    }
    /// 직각으로만 돌렸거나 뒤집은 것인지.
    static func squared(_ t: CGAffineTransform) -> Bool {
        let all = [t.a, t.b, t.c, t.d]
        return all.allSatisfy { abs($0 - $0.rounded()) < 1e-3 && abs($0) < 1.5 } && abs(abs(t.a * t.d - t.b * t.c) - 1) < 1e-3
    }
    /// 돌려 찍은 영상을 바로 세운 화면. 저장된 화소를 세워진 차례로 읽는다.
    static func sheet(_ b: CVPixelBuffer, _ turn: CGAffineTransform) -> Sheet? {
        guard !turn.isIdentity else { return sheet(b) }
        guard squared(turn) else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return Sheet() }
        let up = CGRect(x: 0, y: 0, width: w, height: h).applying(turn), back = turn.inverted(), o = CGPoint(x: up.minX + 0.5, y: up.minY + 0.5).applying(back)
        let right = Int(back.a.rounded()) + Int(back.b.rounded()) * row, down = Int(back.c.rounded()) + Int(back.d.rounded()) * row
        return sheet(p + Int(o.y.rounded(.down)) * row + Int(o.x.rounded(.down)), Int(up.width.rounded()), Int(up.height.rounded()), down, right)
    }
    /// row는 아래로, step은 오른쪽으로 한 화소 가는 거리.
    static func sheet(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ row: Int, _ step: Int = 1) -> Sheet {
        var v = [UInt8](repeating: 0, count: cols * h)
        let edge = (0...cols).map { $0 * w / cols }
        v.withUnsafeMutableBufferPointer { v in
            for y in 0..<h {
                let q = p + y * row
                for c in 0..<cols {
                    var sum = 0, n = 0, x = edge[c]
                    while x < edge[c + 1] { sum += Int(q[x * step]); n += 1; x += 3 }
                    v[y * cols + c] = UInt8(sum / max(1, n))
                }
            }
        }
        return Sheet(h: h, v: v)
    }
    /// 달라진 칸들과 달라진 정도의 평균.
    static func changes(_ a: Sheet, _ b: Sheet) -> (at: [Int32], mean: Double) {
        guard a.h == b.h else { return (Array(0..<Int32(b.v.count)), 255) }
        var at: [Int32] = [], sum = 0
        a.v.withUnsafeBufferPointer { a in b.v.withUnsafeBufferPointer { b in
            for i in 0..<a.count { let d = abs(Int(a[i]) - Int(b[i])); if d > 5 { at.append(Int32(i)); sum += min(d, 32) } }
        } }
        return (at, at.isEmpty ? 0 : Double(sum) / Double(at.count))
    }
    static func bounds(_ at: [Int32], _ h: Int) -> CGRect {
        var x0 = cols, x1 = -1, y0 = h, y1 = -1
        for i in at { let y = Int(i) / cols, x = Int(i) % cols; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        return x1 < 0 ? .zero : CGRect(x: Double(x0) / Double(cols), y: Double(y0) / Double(h), width: Double(x1 - x0 + 1) / Double(cols), height: Double(y1 - y0 + 1) / Double(h))
    }

    /// new의 칸이 old에서 s줄 아래에 있었다고 보고 얼마나 어긋나는지 잰다.
    private static func cost(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>, _ at: [Int32], _ s: Int) -> (cost: Double, seen: Double) {
        var sum = 0, n = 0
        let by = s * cols, all = a.count
        at.withUnsafeBufferPointer { for i in $0 { let j = Int(i) + by; if j >= 0, j < all { sum += min(32, abs(Int(b[Int(i)]) - Int(a[j]))); n += 1 } } }
        return (n == 0 ? 32 : Double(sum) / Double(n), Double(n) / Double(max(1, at.count)))
    }
    private static func thin(_ at: [Int32], _ n: Int) -> [Int32] {
        guard at.count > n else { return at }
        return (0..<n).map { at[$0 * at.count / n] }
    }
    /// 화소보다 작은 만큼까지 맞춘다.
    private static func fine(_ s: Int, _ cost: (Int) -> Double) -> Double {
        let l = cost(s - 1), m = cost(s), r = cost(s + 1), top = max(l, r) - m
        guard top > 0.5 else { return Double(s) }
        let d = (l - r) / (2 * top)
        return Double(s) + (abs(d) < 0.12 ? 0 : max(-0.5, min(0.5, d)))
    }
    private func shift(_ old: Sheet, _ new: Sheet, _ diff: (at: [Int32], mean: Double)) -> (by: Double, pane: CGRect)? {
        let h = new.h, few = Self.thin(diff.at, 700), many = Self.thin(diff.at, 6000)
        return old.v.withUnsafeBufferPointer { a in new.v.withUnsafeBufferPointer { b in
            func rank(_ s: Int, _ at: [Int32]) -> Double { let c = Self.cost(a, b, at, s); return c.seen < 0.2 ? .infinity : c.cost + diff.mean * 0.35 * (1 - c.seen) }
            func fits(_ s: Int) -> Bool { let c = Self.cost(a, b, many, s); return s != 0 && c.seen >= 0.2 && c.cost < diff.mean * 0.42 }
            var best: Int?
            // 스크롤은 이어지므로 앞서 움직인 만큼의 둘레부터 본다.
            if last != 0 {
                let near = (last - 24...last + 24).filter { $0 != 0 }.min { rank($0, few) < rank($1, few) }!
                if fits(near), Self.cost(a, b, many, near).cost < diff.mean * 0.06 { best = near }
            }
            if best == nil {
                let most = h * 85 / 100
                // 줄이 되풀이되는 표에서는 몇 줄 어긋난 곳도 비슷하게 맞는다. 서로 떨어진 후보를 골라 자세히 견준다.
                var peaks: [Int] = []
                for (s, r) in (-most...most).filter({ $0 != 0 }).map({ ($0, rank($0, few)) }).sorted(by: { $0.1 < $1.1 }) where r < .infinity {
                    if !peaks.contains(where: { abs($0 - s) < 8 }) { peaks.append(s) }
                    if peaks.count == 5 { break }
                }
                let all = peaks.map { p in (p - 2...p + 2).filter { $0 != 0 }.map { (s: $0, rank: rank($0, many), cost: Self.cost(a, b, many, $0).cost) }.min { $0.rank < $1.rank }! }
                // 겹치는 곳이 적어도 거의 똑같이 맞으면 그것이다. 비슷비슷하면 덜 어긋나는 것, 그것도 같으면 가던 쪽을 고른다.
                if let top = all.map(\.rank).min(), top < .infinity {
                    func off(_ c: (s: Int, rank: Double, cost: Double)) -> Double { c.cost * (last != 0 && (c.s > 0) == (last > 0) ? 0.95 : 1) }
                    best = all.filter { $0.rank <= top * 1.2 || $0.cost < diff.mean * 0.02 && $0.rank <= top * 1.6 }.min { off($0) < off($1) }?.s
                }
                guard let s = best, fits(s) else { return nil }
            }
            // 글이 옮겨 가면 떠난 자리와 온 자리가 함께 바뀐다. 모두 밝아지거나 모두 어두워진 것은 그 자리에서 나타나거나 사라진 것이다.
            let up = many.count { b[Int($0)] > a[Int($0)] }
            if min(up, many.count - up) * 12 < many.count { return nil }
            // 스크롤이면 있던 것이 옮겨 간 자리에도 보인다. 글이 사라진 빈 자리는 어느 빈 자리와도 맞으므로, 새 화면이 맞는 것만으로는 알 수 없다.
            if let s = best { let went = Self.cost(b, a, many, -s); if went.seen >= 0.2, went.cost >= diff.mean * 0.6 { return nil } }
            guard let s = best, let pane = Self.pane(a, b, diff.at, s, h) else { return nil }
            return (Self.fine(s) { Self.cost(a, b, many, $0).cost }, pane)
        } }
    }
    /// 함께 움직인 곳. 가만히 있는 머리글이나 옆 막대는 빠진다.
    private static func pane(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>, _ at: [Int32], _ s: Int, _ h: Int) -> CGRect? {
        var col = [(n: Int, ok: Int)](repeating: (0, 0), count: cols), row = [Int](repeating: 0, count: h)
        for i in at {
            let j = Int(i) + s * cols; guard j >= 0, j < a.count else { continue }
            let c = Int(i) % cols; col[c].n += 1
            if abs(Int(b[Int(i)]) - Int(a[j])) <= 6 { col[c].ok += 1; row[Int(i) / cols] += 1; row[j / cols] += 1 }
        }
        let moved = (0..<cols).filter { col[$0].n > max(3, h / 200) && col[$0].ok * 10 >= col[$0].n * 6 }
        guard let x0 = moved.first, let x1 = moved.last else { return nil }
        let rows = (0..<h).filter { row[$0] > 0 }
        guard rows.count > 4 else { return nil }
        // 우연히 맞은 몇 줄은 뺀다.
        let y0 = rows[rows.count / 100], y1 = rows[rows.count - 1 - rows.count / 100]
        return CGRect(x: Double(x0) / Double(cols), y: Double(y0) / Double(h), width: Double(x1 - x0 + 1) / Double(cols), height: Double(y1 - y0 + 1) / Double(h))
    }
    /// 여러 장면 앞의 화면과 견주어, 그동안 온 만큼을 바로잡는다.
    private func refine(_ new: Sheet, _ by: Double, _ pane: CGRect) -> Double? {
        guard let base, base.h == new.h else { return nil }
        let guess = Int((gone + by).rounded()), at = Self.thin(Self.changes(base, new).at.filter { let x = (Double(Int($0) % Self.cols) + 0.5) / Double(Self.cols); return x > pane.minX && x < pane.maxX }, 4000)
        guard at.count > 200 else { return nil }
        return base.v.withUnsafeBufferPointer { a in new.v.withUnsafeBufferPointer { b in
            let s = (guess - 3...guess + 3).min { Self.cost(a, b, at, $0).cost < Self.cost(a, b, at, $1).cost }!, c = Self.cost(a, b, at, s)
            guard c.seen > 0.3, c.cost < 5, s != guess - 3, s != guess + 3 else { return nil }
            return Self.fine(s) { Self.cost(a, b, at, $0).cost }
        } }
    }
}

/// 표시 하나가 화면을 따라간 길. 때는 원본의 때, 만큼은 화면 높이가 1이다.
struct Ride: Equatable, Sendable {
    struct Spot: Equatable, Sendable {
        var y = 0.0
        /// 스크롤되는 곳의 위와 아래. 움직인 적이 없으면 없다.
        var pane: ClosedRange<Double>?
        /// 화면이 바뀌어 따라갈 것이 없는 동안.
        var lost = false
        /// 화면이 바뀐 뒤에 그 자리가 더 움직인 만큼. 창이 떴다 닫힌 것이면 보이던 것도 이만큼 옮겨 가 있다.
        var drift = 0.0
    }
    /// 그 때부터의 모습. 처음 것은 아주 옛날부터다.
    private(set) var all: [(t: Double, spot: Spot)] = [(-.infinity, Spot())]
    static let still = Ride()
    /// 한 번도 움직이지 않았는지.
    var isStill: Bool { all.count == 1 }
    static func == (a: Ride, b: Ride) -> Bool { a.all.count == b.all.count && zip(a.all, b.all).allSatisfy { $0.t == $1.t && $0.spot == $1.spot } }

    func at(_ t: Double) -> Spot {
        var lo = 0, hi = all.count
        while hi - lo > 1 { let m = (lo + hi) / 2; if all[m].t <= t + 1e-6 { lo = m } else { hi = m } }
        return all[lo].spot
    }
    /// 따라가지 못한 동안.
    func lost(_ a: Double, _ b: Double) -> [ClosedRange<Double>] {
        all.indices.compactMap { i in
            let from = max(a, all[i].t), to = min(b, i + 1 < all.count ? all[i + 1].t : b)
            return all[i].spot.lost && to > from ? from...to : nil
        }.reduce(into: []) { out, r in if let l = out.last, r.lowerBound - l.upperBound < 1e-6 { out[out.count - 1] = l.lowerBound...r.upperBound } else { out.append(r) } }
    }

    private init() {}
    /// 여러 토막의 길을 이은 것. 처음 것은 아주 옛날부터다.
    init(_ parts: [(t: Double, spot: Spot)]) {
        all = []
        for p in parts where all.last?.spot != p.spot { all.append((all.isEmpty ? -.infinity : p.t, p.spot)) }
        if all.isEmpty { all = [(-.infinity, Spot())] }
    }
    /// a부터 b까지의 길을 by만큼 옮긴 때로.
    func part(_ a: Double, _ b: Double, by: Double) -> [(t: Double, spot: Spot)] { [(a + by, at(a))] + all.filter { $0.t > a + 1e-6 && $0.t < b - 1e-6 }.map { ($0.t + by, $0.spot) } }
    /// at은 표시의 자리를 정한 때, p는 표시가 가리키는 곳.
    init(_ steps: [Glide.Step], at: Double, p: CGPoint) {
        let steps = Self.joined(steps), n = steps.firstIndex { $0.t > at + 1e-6 } ?? steps.count
        var after: [(t: Double, spot: Spot)] = [], before: [(t: Double, spot: Spot)] = []
        func holds(_ r: CGRect, _ s: Spot) -> Bool {
            let y = p.y + s.y + s.drift
            guard p.x > r.minX - 0.015, p.x < r.maxX + 0.015 else { return false }
            if y > r.minY - 0.015, y < r.maxY + 0.015 { return true }
            // 화면 밖으로 밀려 나간 뒤에도 같은 곳이 움직이면 함께 간다.
            guard let q = s.pane, y < q.lowerBound || y > q.upperBound else { return false }
            return min(q.upperBound, r.maxY) - max(q.lowerBound, r.minY) > 0.5 * min(q.upperBound - q.lowerBound, r.height)
        }
        /// 앞이나 뒤로 가며 길을 잇는다. 거꾸로 갈 때는 돌아온 것이 바뀐 것이고, 바뀐 것이 돌아온 것이다.
        func walk(_ list: [Glide.Step], back: Bool) -> [(t: Double, spot: Spot)] {
            var s = Spot(), saved: [(key: Double, spot: Spot)] = [], out: [(t: Double, spot: Spot)] = []
            for e in list {
                let was = s
                switch e.kind {
                case .move:
                    guard holds(e.rect, s) else { break }
                    if s.lost { if !back { s.drift += e.dy } } else { s.y += back ? -e.dy : e.dy; s.pane = min(e.rect.minY, s.pane?.lowerBound ?? 1)...max(e.rect.maxY, s.pane?.upperBound ?? 0) }
                case .cut, .back:
                    let key = e.kind == .back ? e.from ?? e.t : e.t, leaves = back ? e.kind == .back : e.kind == .cut
                    if !leaves, s.lost, let i = saved.lastIndex(where: { $0.key == key }) { s = saved[i].spot; saved.removeSubrange(i...) }
                    else if holds(e.rect, s) {
                        // 따라가지 못하는 동안에도 어느 장면에서 얼마나 움직였는지는 적어 둔다. 그 장면으로 돌아오면 이어진다.
                        if leaves { saved.append((key, s)) } else if !s.lost { saved = [] }
                        s.lost = true; s.drift = 0
                    }
                }
                if s != was { out.append((e.t, s)) }
            }
            return out
        }
        after = walk(Array(steps[n...]), back: false)
        // 뒤로 갈 때 얻은 모습은 그 장면이 나오기 전까지의 것이다.
        let past = walk(steps[..<n].reversed(), back: true)
        before = past.isEmpty ? [(-.infinity, Spot())] : [(-.infinity, past.last!.spot)] + past.indices.reversed().map { i in (past[i].t, i == 0 ? Spot() : past[i - 1].spot) }
        all = before + after
        if let w = all.compactMap(\.spot.pane).reduce(nil, { (r: ClosedRange<Double>?, p) in min(r?.lowerBound ?? 1, p.lowerBound)...max(r?.upperBound ?? 0, p.upperBound) }) {
            for i in all.indices where !all[i].spot.lost { all[i].spot.pane = w }
        }
    }
    /// 이어진 스크롤에서는 장면마다 조금씩 다른 자리를 하나로 본다. 빈 줄이 있는 가장자리도 함께 움직인 곳이다.
    private static func joined(_ all: [Glide.Step]) -> [Glide.Step] {
        var out = all, i = 0
        while i < all.count {
            guard all[i].kind == .move else { i += 1; continue }
            var j = i, r = all[i].rect
            while j + 1 < all.count, all[j + 1].kind == .move, min(r.maxX, all[j + 1].rect.maxX) - max(r.minX, all[j + 1].rect.minX) > 0.5 * min(r.width, all[j + 1].rect.width) { j += 1; r = r.union(all[j].rect) }
            for k in i...j { out[k].rect = r }
            i = j + 1
        }
        return out
    }
}
