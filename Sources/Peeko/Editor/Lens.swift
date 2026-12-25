import AppKit

/// 유리 돋보기. 테두리를 그리지 않고, 가운데는 반듯하게 키우고 가장자리는 렌즈처럼 휘어 돋보기로 보이게 한다.
enum Lens {
    static let style = 2, powers: ClosedRange<CGFloat> = 1.5...4
    /// 유리 바깥으로 그림자가 번지는 자리. 반지름에 대한 비율.
    static let spread: CGFloat = 0.8
    /// 가장자리가 바깥 화면을 조금 끌어들이는 정도. 반지름에 대한 비율.
    static let pull: CGFloat = 0.1

    /// 돋보기 아래의 그림. at은 왼쪽 위 화소의 이미지 좌표, q는 이미지 좌표 하나에 든 화소.
    struct Source { let data: [UInt8]; let w: Int, h: Int; let left: CGFloat, top: CGFloat, q: CGFloat }

    /// area만큼을 그린다. s는 이미지 좌표 하나에 든 화소. 유리 바깥은 그림자만 있는 투명한 그림이다.
    static func render(_ src: Source, rect: CGRect, zoom: CGFloat, area: CGRect, s: CGFloat, w: Int, h: Int) -> CGImage? {
        guard w > 0, h > 0, src.w > 1, src.h > 1 else { return nil }
        let k = Float(min(powers.upperBound, max(powers.lowerBound, zoom))), hw = Float(rect.width / 2), hh = Float(rect.height / 2), r = min(hw, hh)
        // 길쭉하면 휘는 곳이 적어 보이므로 조금 더 넓고 짙게 한다.
        let long = 1 - r / max(hw, hh), rim = r * (0.30 + 0.12 * long), step = Float(1 / s), pull = r * Float(Self.pull)
        let left = Float(area.minX - rect.midX), top = Float(area.maxY - rect.midY)   // 가운데에서 잰 자리
        let sx = Float((rect.midX - src.left) * src.q), sy = Float((src.top - rect.midY) * src.q), q = Float(src.q)
        let bright = tone(src, rect), dim = 1 - bright
        let fall = 0.22 + 0.33 * dim, touch = 0.10 + 0.2 * dim, inner = (0.17 - 0.07 * dim) * (1 + 0.5 * long), sparkle = 0.16 * dim, seam = 0.2 * bright
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let sw = src.w, sh = src.h
        src.data.withUnsafeBufferPointer { (from: UnsafeBufferPointer<UInt8>) in
            out.withUnsafeMutableBufferPointer { (to: inout UnsafeMutableBufferPointer<UInt8>) in
                let s0 = from.baseAddress!, d0 = to.baseAddress!
                /// 가운데에서 (x, y)만큼 떨어진 곳의 색 하나.
                func at(_ x: Float, _ y: Float, _ c: Int) -> Float {
                    let px = min(max(sx + x * q - 0.5, 0), Float(sw) - 1.001), py = min(max(sy - y * q - 0.5, 0), Float(sh) - 1.001)
                    let i = Int(px), j = Int(py), fx = px - Float(i), fy = py - Float(j), p = s0 + (j * sw + i) * 4 + c, n = p + sw * 4
                    let a = Float(p[0]) + (Float(p[4]) - Float(p[0])) * fx, b = Float(n[0]) + (Float(n[4]) - Float(n[0])) * fx
                    return a + (b - a) * fy
                }
                /// 유리의 가장자리까지의 거리(안쪽이 음수)와 바깥으로 향하는 방향.
                func edge(_ x: Float, _ y: Float) -> (d: Float, x: Float, y: Float) {
                    let ex = max(abs(x) - (hw - r), 0) * (x < 0 ? -1 : 1), ey = max(abs(y) - (hh - r), 0) * (y < 0 ? -1 : 1), l = max((ex * ex + ey * ey).squareRoot(), 1e-5)
                    return (l - r, ex / l, ey / l)
                }
                nonisolated(unsafe) let line = { (row: Int) in
                    for col in 0..<w {
                        let x = left + (Float(col) + 0.5) * step, y = top - (Float(row) + 0.5) * step, e = edge(x, y), o = d0 + (row * w + col) * 4
                        let cover = min(1, max(0, 0.5 - e.d / step))
                        // 그림자는 아래로 조금 내려앉는다.
                        var shade: Float = 0
                        if cover < 1 {
                            shade = fall / (1 + exp((edge(x, y + r * 0.13).d + r * 0.02) / (r * 0.085))) + touch * exp(-max(e.d, 0) / (r * 0.05))
                            shade *= max(0, 1 - max(e.d, 0) / (r * Float(Lens.spread)))
                        }
                        guard cover > 0 else { o[3] = UInt8(min(255, shade * 255 + 0.5)); continue }
                        let t = min(1, max(0, -e.d / rim))
                        var c: (Float, Float, Float, Float) = (0, 0, 0, 0)
                        if t >= 1 { c = (at(x / k, y / k, 0), at(x / k, y / k, 1), at(x / k, y / k, 2), at(x / k, y / k, 3)) } else {
                            // 휘는 곳은 그림이 촘촘해져서 네 번 나누어 고른다.
                            for i in 0..<4 {
                                let u = x + (Float(i & 1) - 0.5) * step * 0.5, v = y + (Float(i >> 1) - 0.5) * step * 0.5, g = edge(u, v)
                                let t = min(1, max(0, -g.d / rim)), f = 1 - (1 - (1 - t) * (1 - t)).squareRoot(), spread = 0.03 * (1 - t)
                                func pick(_ tint: Float, _ ch: Int) -> Float {
                                    let kk = k * (1 + tint * spread), m = 1 / kk + (1 - 1 / kk) * f
                                    return at(u * m + g.x * f * pull, v * m + g.y * f * pull, ch) * 0.25
                                }
                                c.0 += pick(-1, 0); c.1 += pick(0, 1); c.2 += pick(1, 2); c.3 += pick(0, 3)
                            }
                        }
                        // 빛은 왼쪽 위에서 들어와 위 가장자리를 비추고 맞은편으로 조금 나간다.
                        let light = -e.x * 0.5 + e.y * 0.866, deep = max(-e.d, 0), thin = exp(-deep / (r * 0.02 + step)), glow = exp(-deep / (r * 0.1))
                        let dark = 1 - inner * glow * min(1, max(0, 0.55 - light * 0.6)), near = (e.d + step * 0.8) / (step * 1.2)
                        let mul = dark * (1 - seam * exp(-near * near)), up = max(light, 0), down = max(-light, 0)
                        let shine = min(1, thin * (0.95 * up * up.squareRoot() + 0.5 * down * down + sparkle) + 0.1 * glow * up)
                        func ink(_ v: Float) -> Float { let g = v * mul; return (g + (255 - g) * shine) * cover }
                        // 가장자리 화소는 유리와 그림자를 나누어 섞는다.
                        let a = (c.3 + (255 - c.3) * shine) * cover, alpha = a + shade * 255 * (1 - cover)
                        o[3] = UInt8(min(255, alpha + 0.5))
                        o[0] = UInt8(min(alpha, ink(c.0)) + 0.5); o[1] = UInt8(min(alpha, ink(c.1)) + 0.5); o[2] = UInt8(min(alpha, ink(c.2)) + 0.5)
                    }
                }
                DispatchQueue.concurrentPerform(iterations: (h + 15) / 16) { part in for row in part * 16..<min(h, part * 16 + 16) { line(row) } }
            }
        }
        guard let p = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// 밑그림이 밝은 정도(0~1). 어두운 화면에서는 가장자리 빛을, 밝은 화면에서는 음영을 살린다.
    private static func tone(_ s: Source, _ r: CGRect) -> Float {
        var sum: Float = 0
        for i in 0..<12 { for j in 0..<12 {
            let x = min(s.w - 1, max(0, Int((r.minX + r.width * (CGFloat(i) + 0.5) / 12 - s.left) * s.q))), y = min(s.h - 1, max(0, Int((s.top - r.minY - r.height * (CGFloat(j) + 0.5) / 12) * s.q))), p = (y * s.w + x) * 4
            sum += 0.299 * Float(s.data[p]) + 0.587 * Float(s.data[p + 1]) + 0.114 * Float(s.data[p + 2]) + 255 - Float(s.data[p + 3])
        } }
        return min(1, sum / 144 / 255)
    }
}

extension Mark {
    var isLens: Bool { tool == .spotlight && style == Lens.style }
}

/// 같은 모습이면 다시 셈하지 않는다.
struct LensCache {
    struct Key: Equatable { let below: Drawing; let rect: CGRect, zoom: CGFloat, area: CGRect, size: CGSize; let place: Layout; let live: Bool }
    var key: Key, image: CGImage
}

extension Renderer {
    /// i번째 돋보기를 그린다. 그 아래에 그려진 화면을 그대로 받아 휘므로, 모자이크로 가린 곳은 돋보기 안에서도 가려진 채다.
    func drawLens(_ i: Int, of d: Drawing, in ctx: CGContext, at place: Layout, from old: (stage: Stage, left: CGFloat)?, depth: Int) {
        let m = d.marks[i], r = m.rect, round = min(r.width, r.height) / 2
        guard round >= 2, depth < 2 else { return }   // 돋보기 위의 돋보기까지만 겹쳐 보인다.
        let t = ctx.ctm, seen = r.insetBy(dx: -round * Lens.spread, dy: -round * Lens.spread).intersection(ctx.boundingBoxOfClipPath)
        guard !seen.isNull, !seen.isEmpty, abs(t.a) > 0.0001, t.b == 0, t.c == 0 else { return }
        // 화면의 화소에 맞춰 흐려지지 않게 한다. 저장할 때가 아니면 너무 큰 돋보기는 조금 성기게 셈한다.
        let dots = seen.applying(t).integral, area = dots.applying(t.inverted())
        let cut = exporting ? 1 : min(1, (3_000_000 / (dots.width * dots.height)).squareRoot())
        let w = max(1, Int((dots.width * cut).rounded())), h = max(1, Int((dots.height * cut).rounded())), s = CGFloat(w) / area.width

        // 자리에 보이는 것보다 나중에 놓은 표시는 돋보기 위에 있다. 이미지, 모자이크, 스포트라이트는 순서와 상관없이 늘 아래다.
        var below = d
        below.marks = d.marks.enumerated().filter { $0.offset < i || $0.element.layer < 3 }.map(\.element)
        let key = LensCache.Key(below: below, rect: r, zoom: m.zoom, area: area, size: CGSize(width: w, height: h), place: place, live: live || tuning)
        if old == nil, let made = lenses[m.id], made.key == key { ctx.draw(made.image, in: area); return }

        let need = r.insetBy(dx: -round * Lens.pull - 2, dy: -round * Lens.pull - 2).intersection(place.out)
        guard !need.isNull, need.width >= 1, need.height >= 1 else { return }
        var q = min(s * m.zoom, max(1, s))
        q = min(q, ((exporting ? 40_000_000 : 5_000_000) / (need.width * need.height)).squareRoot())
        let bw = Int((need.width * q).rounded(.up)), bh = Int((need.height * q).rounded(.up))
        guard let c = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.interpolationQuality = ctx.interpolationQuality == .low ? .low : .high
        c.scaleBy(x: q, y: q); c.translateBy(x: -need.minX, y: -need.maxY + CGFloat(bh) / q)
        draw(below, in: c, at: place, from: old, depth: depth + 1)
        guard let data = c.data else { return }
        let source = Lens.Source(data: Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: bw * bh * 4)), w: bw, h: bh, left: need.minX, top: need.maxY, q: q)
        guard let image = Lens.render(source, rect: r, zoom: m.zoom, area: area, s: s, w: w, h: h) else { return }
        if old == nil, depth == 0, !exporting {
            let ids = Set(d.marks.map(\.id))
            lenses = lenses.filter { ids.contains($0.key) }
            lenses[m.id] = LensCache(key: key, image: image)
        }
        ctx.draw(image, in: area)
    }
}
