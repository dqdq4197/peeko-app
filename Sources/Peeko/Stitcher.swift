import CoreGraphics
import Foundation

/// 같은 영역을 반복해서 찍은 프레임을 세로로 이어 붙인다.
/// 밝기를 줄인 행 단위 특징을 비교해 이동량을 찾고, 움직이지 않는 상·하단 막대는 비교에서 뺀다.
final class Stitcher {
    enum Outcome: Equatable { case first, unchanged, appended(Int), noMatch, limit }

    private static let columns = 64
    static let maxHeight = 30_000
    let width: Int, height: Int
    private(set) var totalHeight = 0
    private var canvas = Data()
    private var previous: [UInt8] = []

    init(width: Int, height: Int) { self.width = width; self.height = height }

    func add(_ image: CGImage) -> Outcome {
        guard image.width == width, image.height == height,
              let pixels = Self.pixels(image, width: width, height: height) else { return .noMatch }
        let features = Self.features(pixels, width: width, height: height)
        guard !previous.isEmpty else {
            canvas = pixels; previous = features; totalHeight = height
            return .first
        }
        if Self.difference(previous, features, from: 0, to: height, shift: 0, step: 1) < 0.15 { return .unchanged }

        let limit = height * 2 / 5
        var top = 0, bottom = 0
        while top < limit, rowDifference(features, top, top) < 1 { top += 1 }
        while bottom < limit, rowDifference(features, height - 1 - bottom, height - 1 - bottom) < 1 { bottom += 1 }
        guard let shift = findShift(features, top: top, bottom: bottom) else { return .noMatch }
        guard totalHeight + shift <= Self.maxHeight else { return .limit }

        // 이전 프레임의 고정 하단을 걷어내고, 새로 드러난 부분과 현재 하단을 붙인다.
        let rowBytes = width * 4
        canvas.removeLast(bottom * rowBytes)
        canvas.append(pixels[((height - bottom - shift) * rowBytes)...])
        totalHeight += shift
        previous = features
        return .appended(shift)
    }

    private func rowDifference(_ f: [UInt8], _ row: Int, _ old: Int) -> Double {
        Self.difference(previous, f, from: row, to: row + 1, shift: old - row, step: 1)
    }

    private func findShift(_ f: [UInt8], top: Int, bottom: Int) -> Int? {
        let end = height - bottom, body = end - top
        let minOverlap = max(16, body / 6)
        guard body > minOverlap else { return nil }
        let step = max(1, body / 250)
        var candidates: [(shift: Int, score: Double)] = []
        for shift in 1...(body - minOverlap) {
            let score = Self.difference(previous, f, from: top, to: end - shift, shift: shift, step: step)
            if score < 8 { candidates.append((shift, score)) }
        }
        candidates.sort { $0.score < $1.score }
        // 가장 비슷한 후보만 모든 행으로 다시 확인한다. 무늬가 없는 겹침은 근거가 되지 못한다.
        var best: (shift: Int, score: Double)?
        for c in candidates.prefix(24) where texture(f, from: top, to: end - c.shift) > 0.8 {
            let score = Self.difference(previous, f, from: top, to: end - c.shift, shift: c.shift, step: 1)
            if score < (best?.score ?? 3) { best = (c.shift, score) }
        }
        return best?.shift
    }

    private func texture(_ f: [UInt8], from: Int, to: Int) -> Double {
        guard to - from > 1 else { return 0 }
        let c = Self.columns
        var sum = 0
        for i in (from * c)..<((to - 1) * c) { sum += abs(Int(f[i]) - Int(f[i + c])) }
        return Double(sum) / Double((to - 1 - from) * c)
    }

    /// 현재 프레임의 row와 이전 프레임의 row+shift를 비교한 평균 차이.
    private static func difference(_ old: [UInt8], _ new: [UInt8], from: Int, to: Int, shift: Int, step: Int) -> Double {
        var sum = 0, rows = 0
        old.withUnsafeBufferPointer { a in
            new.withUnsafeBufferPointer { b in
                var y = from
                while y < to {
                    let i = (y + shift) * columns, j = y * columns
                    var rowSum: Int32 = 0
                    for x in 0..<columns { rowSum &+= abs(Int32(a[i + x]) - Int32(b[j + x])) }
                    sum += Int(rowSum); rows += 1
                    y += step
                }
            }
        }
        return rows == 0 ? .infinity : Double(sum) / Double(rows * columns)
    }

    private static func features(_ pixels: Data, width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: height * columns)
        pixels.withUnsafeBytes { p in
            for y in 0..<height {
                for c in 0..<columns {
                    let x0 = c * width / columns, x1 = max(x0 + 1, (c + 1) * width / columns)
                    var sum = 0
                    for x in x0..<min(x1, width) {
                        let i = (y * width + x) * 4
                        sum += Int(p[i]) + 2 * Int(p[i + 1]) + Int(p[i + 2])
                    }
                    out[y * columns + c] = UInt8(sum / (4 * (min(x1, width) - x0)))
                }
            }
        }
        return out
    }

    private static let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
    private static func pixels(_ image: CGImage, width: Int, height: Int) -> Data? {
        var data = Data(count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: bitmapInfo) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : nil
    }

    func result() -> CGImage? {
        guard totalHeight > 0, let provider = CGDataProvider(data: canvas as CFData) else { return nil }
        return CGImage(width: width, height: totalHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
