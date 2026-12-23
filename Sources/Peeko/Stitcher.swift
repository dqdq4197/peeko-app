import CoreGraphics
import Foundation

/// 같은 영역을 반복해서 찍은 프레임을 세로로 이어 붙인다.
/// 앞 프레임과 달라진 곳만 보고 이동량을 찾으므로, 멈춰 있는 메뉴나 막대가 있어도 헷갈리지 않는다.
/// 이어진 뒤에는 화면의 아래쪽을 새 프레임으로 계속 덮어써서, 떠 있는 단추나 늦게 뜬 그림이 바르게 남는다.
final class Stitcher: @unchecked Sendable {
    enum Outcome: Equatable {
        case first, unchanged, appended(Int)
        /// 이미 찍은 곳을 다시 지나는 중.
        case moved
        case noMatch, limit
    }
    /// 가로 64칸, 세로는 화소 줄마다의 밝기와 거기서 뽑은 윤곽.
    private struct Frame { var light: [UInt8]; var edge: [UInt8] }

    private static let columns = 64
    let width: Int, height: Int
    /// 너무 긴 그림은 다른 앱이 열지 못하고 메모리도 많이 쓴다.
    let maxHeight: Int
    private(set) var totalHeight = 0
    /// 처음 화면에서 지금까지 내려온 거리.
    private(set) var position = 0
    private var deepest = 0, velocity = 0
    private var last: Frame?, tail: Frame?
    private var lastPixels: UnsafeMutablePointer<UInt8>
    private var canvas: UnsafeMutablePointer<UInt8>, capacity: Int
    /// 양옆에 멈춰 있는 메뉴의 폭. 처음 움직였을 때 정한다.
    private var sides: (left: Int, right: Int)?
    /// 메뉴 아래를 채울 한 줄.
    private var backing: [UInt32] = []

    init(width: Int, height: Int, most: Int? = nil) {
        self.width = width; self.height = height
        maxHeight = max(height, most ?? min(60_000, 400_000_000 / (width * 4)))
        capacity = height * 3
        canvas = malloc(capacity * width * 4)!.assumingMemoryBound(to: UInt8.self)
        lastPixels = .allocate(capacity: height * width * 4)
    }
    deinit { free(canvas); lastPixels.deallocate() }

    func add(_ image: CGImage) -> Outcome {
        guard image.width == width, image.height == height,
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: Self.space, bitmapInfo: Self.info) else { return .noMatch }
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return add(c.data!.assumingMemoryBound(to: UInt8.self), rowBytes: c.bytesPerRow)
    }

    /// BGRA 화소.
    func add(_ p: UnsafePointer<UInt8>, rowBytes: Int) -> Outcome {
        let f = features(p, rowBytes)
        guard let last else {
            write(p, rowBytes, rows: 0..<height, at: 0, columns: 0..<width)
            totalHeight = height; keep(f, p, rowBytes); tail = f
            return .first
        }
        var shift = find(f, in: last, near: velocity)
        if shift == nil, position != deepest, let tail, let s = find(f, in: tail, near: 0) { shift = deepest + s - position }
        guard let shift else {
            // 광고처럼 한쪽만 바뀐 것은 놓친 것이 아니다.
            let (changed, all) = motion(f, last)
            return changed * 2 < all ? .unchanged : .noMatch
        }
        if shift == 0 {
            // 늦게 뜬 그림을 채운다.
            if position == deepest { write(p, rowBytes, rows: height / 4..<height, at: position, columns: middle(p, rowBytes)); keep(f, p, rowBytes); tail = f }
            return .unchanged
        }
        if sides == nil {
            guard abs(shift) >= 8 else { return .unchanged }   // 조금 더 움직여야 멈춰 있는 곳을 가려낼 수 있다.
            sides = fixedSides(p, rowBytes, shift)
            let across = middle(p, rowBytes)
            backing = common(p, rowBytes, outside: across)
            fillCorner(0..<across.lowerBound, fromLeft: true); fillCorner(across.upperBound..<width, fromLeft: false)
        }
        position += shift; velocity = shift
        guard position > deepest else { keep(f, p, rowBytes); return .moved }

        let grown = min(position - deepest, maxHeight - totalHeight), full = position - deepest > grown
        guard grown > 0 else { return .limit }
        let (top, bottom) = still(p, rowBytes)
        let from = max(top, min(height / 4, height - bottom - (position - deepest)))
        let old = totalHeight, across = middle(p, rowBytes)
        reserve(old + grown)
        totalHeight = old + grown
        // 메뉴 아래는 메뉴의 바탕색으로 채운다.
        for y in old..<totalHeight {
            let row = canvas + y * width * 4
            backing.withUnsafeBytes { b in
                memcpy(row, b.baseAddress!, across.lowerBound * 4)
                memcpy(row + across.upperBound * 4, b.baseAddress! + across.upperBound * 4, (width - across.upperBound) * 4)
            }
        }
        write(p, rowBytes, rows: from..<min(height, totalHeight - position), at: position, columns: across)
        deepest = position
        keep(f, p, rowBytes); tail = f
        return full ? .limit : .appended(grown)
    }

    // MARK: 이동량

    /// 앞 프레임에서 f의 내용이 얼마나 올라갔는지. 내려가면 음수, 멈춰 있으면 0, 알 수 없으면 nil.
    private func find(_ f: Frame, in old: Frame, near guess: Int) -> Int? {
        let c = Self.columns, h = height
        // 달라졌고 윤곽이 있는 칸만 근거로 쓴다.
        var mask = [UInt8](repeating: 0, count: h * c), perRow = [Int32](repeating: 0, count: h), proof = 0, all = 0, still = 0
        for y in 0..<h { var n: Int32 = 0
            for i in y * c..<(y + 1) * c where f.edge[i] != 0 {
                all += 1
                let d = abs(Int(f.light[i]) - Int(old.light[i]))
                if d > 3 { mask[i] = 255; n += 1; still += min(d, 24) }
            }
            perRow[y] = n; proof += Int(n)
        }
        // 윤곽의 대부분이 제자리면 멈춰 있는 것이다.
        if proof < 12 { return all >= 12 || same(f, old) ? 0 : nil }
        if all > 400, proof * 12 < all { return 0 }
        let base = Double(still) / Double(proof)
        let rows = (0..<h).filter { perRow[$0] > 0 }, few = strideRows(rows, 220)
        let reach = h * 17 / 20
        /// 어긋난 정도와, 근거로 쓴 칸의 비율.
        func cost(_ s: Int, _ rows: [Int], _ sum0: Int, _ enough: Int) -> (cost: Double, seen: Double) {
            var sum: Int32 = 0, n: Int32 = 0
            f.light.withUnsafeBufferPointer { a in old.light.withUnsafeBufferPointer { b in mask.withUnsafeBufferPointer { m in
                for y in rows where y + s >= 0 && y + s < h {
                    let i = y * c, j = (y + s) * c
                    var line: Int32 = 0
                    for x in 0..<c { line &+= min(abs(Int32(a[i + x]) - Int32(b[j + x])), 24) & Int32(m[i + x]) }
                    sum &+= line; n &+= perRow[y]
                }
            } } }
            return Int(n) < enough ? (.infinity, 0) : (Double(sum) / Double(n), Double(n) / Double(sum0))
        }
        func total(_ rows: [Int]) -> Int { rows.reduce(0) { $0 + Int(perRow[$1]) } }
        let sample = total(few), enough = max(6, sample / 9)
        // 조금 겹친 곳만 우연히 맞는 자리보다, 많이 겹치고도 맞는 자리를 앞세운다.
        func rank(_ v: (cost: Double, seen: Double)) -> Double { v.cost + base * 0.5 * (1 - v.seen) }
        var found: [(shift: Int, cost: Double, rank: Double)] = []
        for s in -reach...reach where s != 0 { let v = cost(s, few, sample, enough); if v.cost < base * 0.7 { found.append((s, v.cost, rank(v))) } }
        found.sort { $0.rank < $1.rank }
        // 비슷한 후보는 모든 줄로 다시 재고, 똑같은 칸이 되풀이되면 움직이던 빠르기에 가까운 것을 고른다.
        var best: (shift: Int, cost: Double, rank: Double)?
        for k in found.prefix(16) {
            let v = cost(k.shift, rows, proof, max(12, proof / 9)), order = rank(v) + base * 0.03 * Double(abs(k.shift - guess)) / Double(h)
            if order < best?.rank ?? .infinity { best = (k.shift, v.cost, order) }
        }
        guard let best else { return nil }
        if best.cost < base * 0.38 { return best.shift }
        // 움직이는 그림이 섞이면 덜 맞는다. 그래도 다른 자리보다 뚜렷하게 잘 맞으면 믿는다.
        let rival = found.first { abs($0.shift - best.shift) > 3 }?.cost ?? base * 0.7
        let closer = abs(best.shift - guess) < h / 5
        return best.cost < base * (closer ? 0.65 : 0.5) && best.cost < rival * (closer ? 0.8 : 0.6) ? best.shift : nil
    }
    private func strideRows(_ r: [Int], _ n: Int) -> [Int] { r.count <= n ? r : stride(from: 0, to: r.count, by: max(1, r.count / n)).map { r[$0] } }
    private func same(_ a: Frame, _ b: Frame) -> Bool {
        var n = 0
        for i in a.light.indices where abs(Int(a.light[i]) - Int(b.light[i])) > 3 { n += 1 }
        return n < 12
    }
    private func motion(_ f: Frame, _ old: Frame) -> (changed: Int, all: Int) {
        var n = 0, all = 0
        for i in f.light.indices where f.edge[i] != 0 { all += 1; if abs(Int(f.light[i]) - Int(old.light[i])) > 3 { n += 1 } }
        return (n, all)
    }

    // MARK: 멈춰 있는 곳

    /// 위아래에 그대로 있는 줄 수.
    private func still(_ p: UnsafePointer<UInt8>, _ rowBytes: Int) -> (top: Int, bottom: Int) {
        func same(_ y: Int) -> Bool {
            let a = p + y * rowBytes, b = lastPixels + y * width * 4
            for x in stride(from: 0, to: width * 4, by: 12) where abs(Int(a[x + 1]) - Int(b[x + 1])) > 6 { return false }
            return true
        }
        let limit = height * 2 / 5
        var top = 0, bottom = 0
        while top < limit, same(top) { top += 1 }
        while bottom < limit, same(height - 1 - bottom) { bottom += 1 }
        return (top, bottom)
    }
    /// 화소 열이 그대로인지. 메뉴의 고른 줄만 바뀐 정도는 그대로로 본다.
    private func holds(_ x: Int, _ p: UnsafePointer<UInt8>, _ rowBytes: Int) -> Bool {
        var moved = 0
        for y in stride(from: 0, to: height, by: 4) where abs(Int(p[y * rowBytes + x * 4 + 1]) - Int(lastPixels[(y * width + x) * 4 + 1])) > 6 { moved += 1 }
        return moved * 32 < height   // 줄의 8분의 1
    }
    /// 내용이 움직였는데도 그대로이고, 위아래로 넓게 무언가 그려져 있는 가장자리. 빈 여백과 떠 있는 단추는 메뉴로 보지 않는다.
    private func fixedSides(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, _ shift: Int) -> (Int, Int) {
        let bars = still(p, rowBytes), body = max(1, height - bars.top - bars.bottom)
        func drawn(_ x: Int) -> Int {
            var parts = 0
            for y in stride(from: max(bars.top, bars.top - shift), to: min(height - bars.bottom, height - bars.bottom - shift), by: 2) where abs(Int(p[y * rowBytes + x * 4 + 1]) - Int(lastPixels[((y + shift) * width + x) * 4 + 1])) > 6 { parts |= 1 << ((y - bars.top) * 8 / body) }
            return parts
        }
        func run(_ order: [Int]) -> Int {
            var width = 0, parts = 0
            for (i, x) in order.enumerated() {
                guard holds(x, p, rowBytes) else { break }
                let d = drawn(x)
                if d != 0 { parts |= d; width = i + 1 }
            }
            return parts.nonzeroBitCount >= 4 && width < self.width * 3 / 5 ? width : 0
        }
        return (run(Array(0..<width)), run((0..<width).reversed()))
    }
    /// 이번 프레임에서 덮어쓸 열. 메뉴 자리까지 내용이 지나가기 시작하면 그곳도 쓴다.
    private func middle(_ p: UnsafePointer<UInt8>, _ rowBytes: Int) -> Range<Int> {
        guard let sides else { return 0..<width }
        var a = 0, b = width
        while a < sides.left, holds(a, p, rowBytes) { a += 1 }
        while b > width - sides.right, holds(b - 1, p, rowBytes) { b -= 1 }
        return a..<max(a, b)
    }

    // MARK: 화소

    private func features(_ p: UnsafePointer<UInt8>, _ rowBytes: Int) -> Frame {
        let c = Self.columns, w = width, h = height
        var f = Frame(light: [UInt8](repeating: 0, count: h * c), edge: [UInt8](repeating: 0, count: h * c))
        let cuts = (0...c).map { $0 * w / c }
        f.light.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out, p = p
            DispatchQueue.concurrentPerform(iterations: (h + 63) / 64) { part in
                for y in part * 64..<min(h, part * 64 + 64) {
                    let row = p + y * rowBytes
                    for k in 0..<c {
                        var sum: Int32 = 0
                        for x in cuts[k]..<cuts[k + 1] { sum &+= Int32(row[x * 4]) &+ 2 &* Int32(row[x * 4 + 1]) &+ Int32(row[x * 4 + 2]) }
                        out[y * c + k] = UInt8(sum / Int32(4 * max(1, cuts[k + 1] - cuts[k])))
                    }
                }
            }
        }
        f.light.withUnsafeBufferPointer { l in f.edge.withUnsafeMutableBufferPointer { e in
            for i in c..<h * c where abs(Int32(l[i]) - Int32(l[i - c])) > 4 || (i % c != 0 && abs(Int32(l[i]) - Int32(l[i - 1])) > 6) { e[i] = 1 }
        } }
        return f
    }
    private func keep(_ f: Frame, _ p: UnsafePointer<UInt8>, _ rowBytes: Int) {
        last = f
        for y in 0..<height { memcpy(lastPixels + y * width * 4, p + y * rowBytes, width * 4) }
    }
    private func write(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, rows: Range<Int>, at: Int, columns: Range<Int>) {
        for y in rows { memcpy(canvas + ((at + y) * width + columns.lowerBound) * 4, p + y * rowBytes + columns.lowerBound * 4, columns.count * 4) }
    }
    /// 세로줄마다 가장 많이 나온 색. 맨 아랫줄을 그대로 늘리면 창의 둥근 모서리나 글자가 줄무늬로 남는다.
    private func common(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, outside: Range<Int>) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: width)
        let rows = Array(stride(from: height / 20, to: height - height / 20, by: max(1, height / 200)))
        for x in 0..<width where !outside.contains(x) {
            var seen: [UInt32: Int] = [:]
            for y in rows { seen[(p + y * rowBytes + x * 4).withMemoryRebound(to: UInt32.self, capacity: 1) { $0.pointee }, default: 0] += 1 }
            out[x] = seen.max { ($0.value, $0.key) < ($1.value, $1.key) }!.key
        }
        return out
    }
    /// 메뉴 끝에 남은 창의 둥근 모서리를 메운다. 구석에서 시작해 위로 갈수록 좁아지는 모양일 때만 손댄다.
    private func fillCorner(_ side: Range<Int>, fromLeft: Bool) {
        let most = min(side.count - 1, height / 6, 90)
        guard most > 0 else { return }
        func run(_ y: Int) -> Int {
            (0..<side.count).first { i in
                let x = fromLeft ? side.lowerBound + i : side.upperBound - 1 - i, p = canvas + (y * width + x) * 4
                return withUnsafeBytes(of: backing[x]) { b in (0..<3).allSatisfy { abs(Int(p[$0]) - Int(b[$0])) <= 3 } }
            } ?? side.count
        }
        var runs: [Int] = []
        while runs.count <= most {
            let n = run(height - 1 - runs.count)
            if n == 0 { break }
            guard n <= (runs.last ?? most) else { return }
            runs.append(n)
        }
        guard runs.count <= most else { return }
        for (k, n) in runs.enumerated() { for i in 0..<n {
            let x = fromLeft ? side.lowerBound + i : side.upperBound - 1 - i
            _ = withUnsafeBytes(of: backing[x]) { memcpy(canvas + ((height - 1 - k) * width + x) * 4, $0.baseAddress!, 4) }
        } }
    }
    private func reserve(_ rows: Int) {
        guard rows > capacity else { return }
        capacity = min(maxHeight, max(rows, capacity * 3 / 2))
        canvas = realloc(canvas, capacity * width * 4)!.assumingMemoryBound(to: UInt8.self)
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// 끝에서 튕기며 드러난 빈 자리. 되돌아온 만큼이 모두 비었을 때만 덜어 낸다.
    private var bounce: Int {
        let n = deepest - position
        guard n > 0, n < height / 2, totalHeight > height + n else { return 0 }
        for y in (totalHeight - n)..<totalHeight where memcmp(canvas + y * width * 4, canvas + (totalHeight - n - 1) * width * 4, width * 4) != 0 { return 0 }
        return n
    }
    /// 아래쪽 일부. 이어 붙이는 동안 미리 보여 줄 때 쓴다.
    func preview(width small: Int, height tall: Int) -> CGImage? {
        let rows = min(totalHeight, tall * width / small), first = totalHeight - rows, shown = max(1, rows * small / width)
        guard rows > 0, let c = CGContext(data: nil, width: small, height: shown, bitsPerComponent: 8, bytesPerRow: 0, space: Self.space, bitmapInfo: Self.info) else { return nil }
        guard let d = CGDataProvider(data: Data(bytesNoCopy: canvas + first * width * 4, count: rows * width * 4, deallocator: .none) as CFData),
              let i = CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.space, bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        c.interpolationQuality = .low
        c.draw(i, in: CGRect(x: 0, y: 0, width: small, height: shown))
        return c.makeImage()
    }
    func result() -> CGImage? {
        let rows = totalHeight - bounce
        guard totalHeight > 0, let provider = CGDataProvider(data: Data(bytes: canvas, count: rows * width * 4) as CFData) else { return nil }
        return CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.space,
                       bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
