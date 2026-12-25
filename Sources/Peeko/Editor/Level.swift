import CoreGraphics
import Vision

/// 사진이 얼마나 기울었는지 찾는다. 모두 이 Mac 안에서 셈한다.
enum Level {
    /// 이보다 많이 기운 것은 일부러 그렇게 찍은 것으로 본다.
    static let reach = 20.0
    /// 시계 방향으로 기운 정도(도). 기준으로 삼을 선이 없으면 nil.
    static func find(in image: CGImage) -> Double? {
        // 글이나 건물처럼 곧은 선이 많으면 선의 방향이 가장 정확하다. 풍경은 지평선을 찾는다.
        Edges(image)?.peak(within: reach, share: 0.22) ?? horizon(in: image)
    }
    /// 지평선의 기울기. 한 번만 물으면 엉뚱한 답이 섞여서, 조금씩 돌려 가며 물어 답이 모일 때만 믿는다.
    static func horizon(in image: CGImage) -> Double? {
        var found: [Double] = []
        for by in stride(from: -15.0, through: 15, by: 3) {
            let r = VNDetectHorizonRequest()
            guard let turned = turned(image, by) else { continue }
            try? VNImageRequestHandler(cgImage: turned).perform([r])
            if let o = r.results?.first, o.confidence >= 0.5 { found.append(Double(o.angle) * 180 / .pi - by) }
        }
        let best = found.map { a in found.filter { abs($0 - a) <= 0.8 } }.max { $0.count < $1.count } ?? []
        guard best.count >= 4, best.count * 5 >= found.count * 3 else { return nil }
        let a = best.sorted()[best.count / 2], near = best.filter { abs($0 - a) <= 0.4 }
        let mean = near.reduce(0, +) / Double(near.count)
        return abs(mean) <= reach ? mean : nil
    }
    /// 시계 방향으로 돌린 가운데 부분. 빈 모서리가 들어가지 않게 안쪽만 쓴다.
    private static func turned(_ image: CGImage, _ by: Double) -> CGImage? {
        let k = min(1, 700 / Double(max(image.width, image.height))), w = Double(image.width) * k, h = Double(image.height) * k
        let a = abs(by) * .pi / 180, inner = 1 / (cos(a) + sin(a) * max(w / h, h / w))
        guard let c = CGContext(data: nil, width: Int(w * inner), height: Int(h * inner), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.translateBy(x: CGFloat(c.width) / 2, y: CGFloat(c.height) / 2); c.rotate(by: -by * .pi / 180)
        c.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return c.makeImage()
    }

    /// 밝기가 바뀌는 곳마다 선이 가로나 세로에서 벗어난 각도를 모은 것.
    struct Edges {
        private static let step = 0.1, half = 450
        private var bins = [Double](repeating: 0, count: half * 2 + 1), total = 0.0

        init?(_ image: CGImage) {
            let k = min(1, 900 / Double(max(image.width, image.height))), w = Int(Double(image.width) * k), h = Int(Double(image.height) * k)
            guard w > 40, h > 40, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            // 또렷한 선은 계단처럼 끊겨 실제보다 덜 기운 것으로 재어진다. 먼저 부드럽게 만든다.
            let raw = c.data!.assumingMemoryBound(to: UInt8.self)
            var p = (0..<w * h).map { Float(raw[$0]) }, q = p
            func smooth(_ from: [Float], _ to: inout [Float], _ d: Int) {
                for i in d * 3..<w * h - d * 3 { to[i] = (from[i - d * 3] + from[i + d * 3] + 6 * (from[i - d * 2] + from[i + d * 2]) + 15 * (from[i - d] + from[i + d]) + 20 * from[i]) / 64 }
            }
            smooth(p, &q, 1); smooth(q, &p, w)
            for y in 4..<h - 4 { for x in 4..<w - 4 {
                func v(_ dx: Int, _ dy: Int) -> Double { Double(p[(y + dy) * w + x + dx]) }
                // 방향이 고르게 나오는 3×3 셈(Scharr).
                let gx = 3 * (v(1, -1) - v(-1, -1)) + 10 * (v(1, 0) - v(-1, 0)) + 3 * (v(1, 1) - v(-1, 1))
                let gy = 3 * (v(-1, 1) - v(-1, -1)) + 10 * (v(0, 1) - v(0, -1)) + 3 * (v(1, 1) - v(1, -1))
                let m = (gx * gx + gy * gy).squareRoot()
                guard m > 200 else { continue }   // 잔티와 부드러운 명암은 뺀다.
                var a = atan2(gy, gx) * 180 / .pi
                a -= (a / 90).rounded() * 90
                let weight = min(m, 1600) * (abs(gy) > abs(gx) ? 1.5 : 1)   // 올려다본 건물의 세로선은 기울기 마련이라 가로선을 더 믿는다.
                bins[Int((a / Self.step).rounded()) + Self.half] += weight; total += weight
            } }
            guard total > 0 else { return nil }
        }
        /// within 안쪽의 가장 뚜렷한 방향. 전체에서 share만큼은 그 방향이어야 한다.
        func peak(within: Double, share: Double) -> Double? {
            func mass(_ a: Double, _ r: Double) -> (sum: Double, mean: Double) {
                let from = max(0, Int(((a - r) / Self.step).rounded()) + Self.half), to = min(bins.count - 1, Int(((a + r) / Self.step).rounded()) + Self.half)
                guard from <= to else { return (0, a) }
                var s = 0.0, t = 0.0
                for i in from...to { s += bins[i]; t += bins[i] * Double(i - Self.half) * Self.step }
                return (s, s > 0 ? t / s : a)
            }
            var best = (at: 0.0, sum: 0.0)
            for i in stride(from: -within, through: within, by: Self.step) { let m = mass(i, 0.7).sum; if m > best.sum { best = (i, m) } }
            guard best.sum / total >= share else { return nil }
            var a = best.at
            for _ in 0..<6 { a = mass(a, 0.9).mean }
            return abs(a) <= within + 0.5 ? a : nil
        }
    }
}
