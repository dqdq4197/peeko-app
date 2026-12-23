import CoreGraphics
import Foundation

/// 같은 영역을 반복해서 찍은 프레임을 세로로 이어 붙인다.
/// 앞 프레임과 달라진 곳만 보고 이동량을 찾으므로, 멈춰 있는 메뉴나 막대가 있어도 헷갈리지 않는다.
/// 줄 번호는 처음 화면의 맨 위가 0이고, 위로 자란 줄은 음수다.
/// 이어진 뒤에는 자라는 쪽을 새 프레임으로 계속 덮어써서, 떠 있는 단추나 늦게 뜬 그림이 바르게 남는다.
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
    /// 담은 줄의 범위.
    private var top = 0, bottom = 0
    var totalHeight: Int { bottom - top }
    /// 담은 그림의 맨 위에서 지금 보는 화면까지의 거리.
    var offset: Int { position - top }
    /// 마지막으로 자란 쪽.
    private(set) var upward = false
    private(set) var position = 0
    private var deepest = 0, highest = 0, velocity = 0
    private var last: Frame?, tail: Frame?, head: Frame?
    private var lastPixels: UnsafeMutablePointer<UInt8>
    /// 처음 화면과 그 아래. 위로 자란 줄은 above에 아래에서 위 순서로 담는다.
    private var canvas: UnsafeMutablePointer<UInt8>, capacity: Int
    private var above: UnsafeMutablePointer<UInt8>?, aboveCapacity = 0
    /// 양옆에 멈춰 있는 메뉴의 폭. 처음 움직였을 때 정한다.
    private var sides: (left: Int, right: Int)?
    /// 메뉴 아래를 채울 한 줄.
    private var backing: [UInt32] = []
    /// 모서리를 메운 처음 화면. 위로 자랄 때마다 메뉴를 맨 위로 옮기는 데 쓴다.
    private var menu: [UInt8] = []
    private var bars = (top: 0, bottom: 0), across = 0..<0

    init(width: Int, height: Int, most: Int? = nil) {
        self.width = width; self.height = height
        maxHeight = max(height, most ?? min(60_000, 400_000_000 / (width * 4)))
        capacity = height * 3
        canvas = malloc(capacity * width * 4)!.assumingMemoryBound(to: UInt8.self)
        lastPixels = .allocate(capacity: height * width * 4)
    }
    deinit { free(canvas); free(above); lastPixels.deallocate() }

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
            bottom = height; across = 0..<width; keep(f, p, rowBytes); tail = f; head = f
            return .first
        }
        var shift = find(f, in: last, near: velocity)
        if shift == nil, position != deepest, let tail, let s = find(f, in: tail, near: 0) { shift = deepest + s - position }
        if shift == nil, position != highest, let head, let s = find(f, in: head, near: 0) { shift = highest + s - position }
        guard let shift else {
            // 광고처럼 한쪽만 바뀐 것은 놓친 것이 아니다.
            let (changed, all) = motion(f, last)
            return changed * 2 < all ? .unchanged : .noMatch
        }
        if shift == 0 {
            // 늦게 뜬 그림을 채운다.
            guard position == deepest || position == highest else { return .unchanged }
            let low = position == deepest ? (deepest == highest ? 0 : height / 4) : 0
            let high = position == deepest ? min(height, bottom - position) : min(height - bars.bottom, height * 3 / 4)
            write(p, rowBytes, rows: max(low, top - position)..<high, at: position, columns: middle(p, rowBytes))
            keep(f, p, rowBytes)
            if position == deepest { tail = f }
            if position == highest { head = f }
            return .unchanged
        }
        if sides == nil {
            guard abs(shift) >= 8 else { return .unchanged }   // 조금 더 움직여야 멈춰 있는 곳을 가려낼 수 있다.
            let found = fixedSides(p, rowBytes, shift)
            sides = found
            across = middle(p, rowBytes)
            backing = common(p, rowBytes, outside: across)
            fillCorner(0..<across.lowerBound, fromLeft: true); fillCorner(across.upperBound..<width, fromLeft: false)
            if found.left + found.right > 0 { menu = Array(UnsafeBufferPointer(start: canvas, count: height * width * 4)) }
        }
        position += shift; velocity = shift
        bars = still(p, rowBytes); across = middle(p, rowBytes)
        defer { keep(f, p, rowBytes) }
        if position > deepest { return growDown(p, rowBytes, f) }
        if position < highest { return growUp(p, rowBytes, f) }
        return .moved
    }
    private func growDown(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, _ f: Frame) -> Outcome {
        let raw = position - deepest, grown = min(raw, maxHeight - totalHeight)
        guard grown > 0 else { return .limit }
        upward = false
        reserve(bottom + grown)
        for y in bottom..<bottom + grown { fillSides(y) }   // 메뉴 아래는 메뉴의 바탕색으로 채운다.
        bottom += grown; deepest = position; tail = f
        // 위쪽에 멈춰 있는 막대는 빼고, 앞 프레임의 아래쪽 막대와 그 근처에 떠 있던 단추는 덮는다.
        let from = max(bars.top, min(height / 4, height - max(bars.bottom, height / 4) - raw))
        write(p, rowBytes, rows: from..<min(height, bottom - position), at: position, columns: across)
        return grown < raw ? .limit : .appended(grown)
    }
    private func growUp(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, _ f: Frame) -> Outcome {
        let raw = highest - position, grown = min(raw, maxHeight - totalHeight)
        guard grown > 0 else { return .limit }
        upward = true
        reserveAbove(grown - top)
        let old = top
        top -= grown; highest = position; head = f
        moveMenu(from: old, to: top)
        // 아래쪽에 멈춰 있는 입력칸은 빼고, 앞 프레임의 위쪽 막대와 그 근처에 떠 있던 단추는 덮는다.
        let to = min(height - bars.bottom, max(height * 3 / 4, max(bars.top, height / 4) + raw))
        write(p, rowBytes, rows: (top - position)..<max(top - position, to), at: position, columns: across)
        return grown < raw ? .limit : .appended(grown)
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
        if all > 400, proof * 12 < all { return creep(f, old) }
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
    /// 바뀐 곳이 적을 때, 화면이 몇 px 기어간 것인지 작은 그림만 바뀐 것인지 가린다. 기어갔다면 그만큼 옮겼을 때 거의 모든 곳이 맞는다.
    private func creep(_ f: Frame, _ old: Frame) -> Int {
        let c = Self.columns, h = height, cells = across.lowerBound * c / width..<max(1, across.upperBound * c / width)
        func off(_ s: Int) -> Int {
            var n = 0
            f.light.withUnsafeBufferPointer { a in old.light.withUnsafeBufferPointer { b in f.edge.withUnsafeBufferPointer { e in
                for y in 8..<h - 8 { for i in y * c + cells.lowerBound..<y * c + cells.upperBound where e[i] != 0 && abs(Int32(a[i]) - Int32(b[i + s * c])) > 3 { n += 1 } }
            } } }
            return n
        }
        let best = (-8...8).filter { $0 != 0 }.map { (shift: $0, off: off($0)) }.min { $0.off < $1.off }!
        return best.off * 2 < off(0) ? best.shift : 0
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
    private func fixedSides(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, _ shift: Int) -> (left: Int, right: Int) {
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
            return parts.nonzeroBitCount >= 4 && width < self.width * 3 / 5 ? whole(order, width) : 0
        }
        /// 위아래 막대 높이에 걸친 항목이 더 길면 그 끝까지 메뉴로 본다. 화면을 가로지르는 막대라면 그대로 둔다.
        func whole(_ order: [Int], _ width: Int) -> Int {
            func green(_ x: Int, _ y: Int) -> Int { Int(p[y * rowBytes + x * 4 + 1]) }
            var rows = Array(0..<bars.top) + Array(height - bars.bottom..<height), n = width
            let base = backdrop(order[width - 1])
            rows = rows.filter { abs(green(order[width - 1], $0) - base) > 6 }
            while !rows.isEmpty, n < order.count {
                rows = rows.filter { abs(green(order[n], $0) - green(order[n - 1], $0)) <= 6 }
                if rows.isEmpty { break }
                n += 1
                if n > width * 3 / 2 + 8 { return width }
            }
            return n
        }
        func backdrop(_ x: Int) -> Int {
            var seen = [Int](repeating: 0, count: 256)
            for y in stride(from: 0, to: height, by: 4) { seen[Int(p[y * rowBytes + x * 4 + 1])] += 1 }
            return seen.indices.max { seen[$0] < seen[$1] }!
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
    private func row(_ y: Int) -> UnsafeMutablePointer<UInt8> { y >= 0 ? canvas + y * width * 4 : above! + (-y - 1) * width * 4 }
    private func write(_ p: UnsafePointer<UInt8>, _ rowBytes: Int, rows: Range<Int>, at: Int, columns: Range<Int>) {
        for y in rows { memcpy(row(at + y) + columns.lowerBound * 4, p + y * rowBytes + columns.lowerBound * 4, columns.count * 4) }
    }
    private func copySides(_ from: UnsafeRawPointer, to y: Int) {
        let r = row(y), b = across.upperBound * 4
        memcpy(r, from, across.lowerBound * 4)
        memcpy(r + b, from + b, width * 4 - b)
    }
    private func fillSides(_ y: Int) { backing.withUnsafeBytes { copySides($0.baseAddress!, to: y) } }
    /// 메뉴는 늘 그림의 맨 위에 둔다.
    private func moveMenu(from old: Int, to new: Int) {
        guard !menu.isEmpty else { return }
        menu.withUnsafeBytes { m in for y in 0..<height { copySides(m.baseAddress! + y * width * 4, to: new + y) } }
        for y in new + height..<max(new + height, min(bottom, old + height)) { fillSides(y) }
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
        capacity = max(rows, min(maxHeight, capacity * 3 / 2))
        canvas = realloc(canvas, capacity * width * 4)!.assumingMemoryBound(to: UInt8.self)
    }
    private func reserveAbove(_ rows: Int) {
        guard rows > aboveCapacity else { return }
        aboveCapacity = max(rows, min(maxHeight, max(height * 2, aboveCapacity * 3 / 2)))
        above = realloc(above, aboveCapacity * width * 4)!.assumingMemoryBound(to: UInt8.self)
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private func same(_ a: Int, _ b: Int) -> Bool { memcmp(row(a) + across.lowerBound * 4, row(b) + across.lowerBound * 4, across.count * 4) == 0 }
    /// 끝에서 튕기며 드러난 빈 자리. 되돌아온 만큼이 모두 비었을 때만 덜어 낸다.
    private var bounce: (top: Int, bottom: Int) {
        var out = (top: 0, bottom: 0)
        let n = deepest - position
        if n > 0, n < height / 2, totalHeight > height + n, (bottom - n..<bottom).allSatisfy({ same($0, bottom - n - 1) }) { out.bottom = n }
        let m = position - highest
        if m > 0, m < height / 2, totalHeight > height + m, (top..<top + m).allSatisfy({ same($0, top + m) }) { out.top = m }
        // 맨 위에서 시작해 살짝 당겼다가 아래로 내려간 것.
        else if top < 0, top > -height / 2, position > 0, (top..<0).allSatisfy({ same($0, 0) }) { out.top = -top }
        return out
    }
    /// 미리보기에 보일 줄. 지금 보는 자리가 늘 들어오게 하고, 벗어나려 할 때만 그만큼 밀린다. 자라는 끝을 보고 있으면 그 끝에 붙는다.
    private var seen: (width: Int, from: Int)?
    func window(width small: Int, height tall: Int) -> Range<Int> {
        let k = Double(width) / Double(small)
        let a = Int((Double(top) / k).rounded(.up)), b = max(a, Int((Double(bottom) / k).rounded(.down)))
        guard b - a > tall else { return a..<b }
        let p = Int((Double(position) / k).rounded(.down)), q = Int((Double(position + height) / k).rounded(.up))
        var from = seen?.width == small ? seen!.from : upward ? a : b - tall
        if q - p >= tall { from = upward ? p : q - tall } else {
            let room = min(tall * 3 / 20, (tall - (q - p)) / 2)
            from = max(q + room - tall, min(p - room, from))
        }
        from = max(a, min(b - tall, from))
        return from..<from + tall
    }
    /// 미리보기와, 그 그림이 전체의 맨 위에서 얼마나 내려온 곳인지(그림 화소), 위아래로 더 있는지.
    func peek(width small: Int, height tall: Int) -> (image: CGImage, from: Double, above: Bool, below: Bool)? {
        let w = window(width: small, height: tall)
        guard let i = preview(width: small, height: tall) else { return nil }
        let k = Double(width) / Double(small), t = Double(top) / k
        return (i, Double(w.lowerBound) - t, Double(w.lowerBound) - t >= 1, Double(bottom) / k - Double(w.upperBound) >= 1)
    }
    /// 미리보기를 다시 그려야 할 만큼 자리가 밀렸는지.
    func slid(width small: Int, height tall: Int) -> Bool { seen?.width != small || seen?.from != window(width: small, height: tall).lowerBound }
    /// 지금 보는 자리 둘레의 그림. 이어 붙이는 동안 미리 보여 줄 때 쓴다.
    /// 줄 번호를 기준으로 화소를 고르므로, 그림이 어느 쪽으로 자라도 같은 줄은 늘 똑같이 그려진다. 그래야 떨리지 않는다.
    func preview(width small: Int, height tall: Int) -> CGImage? {
        guard totalHeight > 0 else { return nil }
        let k = Double(width) / Double(small)
        let shown = window(width: small, height: tall), a = shown.lowerBound, b = shown.upperBound
        seen = (small, a)
        guard b > a, let c = CGContext(data: nil, width: small, height: b - a, bitsPerComponent: 8, bytesPerRow: small * 4, space: Self.space, bitmapInfo: Self.info) else { return nil }
        let out = c.data!.assumingMemoryBound(to: UInt8.self), n = 4
        // 한 칸을 가로세로 네 곳씩 골라 평균 낸다.
        let xs = (0..<small * n).map { min(width - 1, Int((Double($0) + 0.5) * k / Double(n))) * 4 }
        nonisolated(unsafe) let o = out
        let first = a
        DispatchQueue.concurrentPerform(iterations: (b - a + 31) / 32) { part in
            var sum = [Int32](repeating: 0, count: small * 3)
            for y in part * 32..<min(b - first, part * 32 + 32) {
                for i in sum.indices { sum[i] = 0 }
                for m in 0..<n {
                    let at = Int(((Double(y + first) + (Double(m) + 0.5) / Double(n)) * k).rounded(.down)), r = row(min(bottom - 1, max(top, at)))
                    for x in 0..<small { for q in 0..<n { let p = r + xs[x * n + q]; sum[x * 3] &+= Int32(p[0]); sum[x * 3 + 1] &+= Int32(p[1]); sum[x * 3 + 2] &+= Int32(p[2]) } }
                }
                let line = o + y * small * 4
                for x in 0..<small { for q in 0..<3 { line[x * 4 + q] = UInt8(sum[x * 3 + q] / Int32(n * n)) }; line[x * 4 + 3] = 255 }
            }
        }
        return c.makeImage()
    }
    /// 다 이어 붙인 그림. here면 지나친 쪽을 지금 보는 화면까지 잘라 낸다.
    func result(here: Bool = false) -> CGImage? {
        guard totalHeight > 0 else { return nil }
        var a = top, b = bottom
        if here {
            // 잘린 끝에도 지금 보이는 막대나 입력칸이 남도록 지금 화면을 한 번 덮는다.
            if upward {
                write(lastPixels, width * 4, rows: 0..<min(height - bars.bottom, height * 3 / 4), at: position, columns: across)
                a = position
            } else {
                b = min(bottom, position + height)
                write(lastPixels, width * 4, rows: max(bars.top, height / 4)..<b - position, at: position, columns: across)
            }
        } else { let n = bounce; a += n.top; b -= n.bottom }
        if a != top { moveMenu(from: top, to: a) }
        var data = Data(count: (b - a) * width * 4)
        data.withUnsafeMutableBytes { out in
            let o = out.baseAddress!, n = width * 4
            for y in a..<max(a, min(0, b)) { memcpy(o + (y - a) * n, row(y), n) }
            if b > 0 { let s = max(0, a); memcpy(o + (s - a) * n, canvas + s * n, (b - s) * n) }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: b - a, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.space,
                       bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
