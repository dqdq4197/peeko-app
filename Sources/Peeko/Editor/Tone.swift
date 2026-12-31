import AppKit
import CoreImage

/// 사진의 빛과 색. 원본은 그대로 두고 그릴 때마다 입힌다. 0이 원본이고 -1부터 1까지, 또렷하게만 0부터 1까지다.
struct Tone: Codable, Equatable, Hashable {
    var light: CGFloat = 0, contrast: CGFloat = 0, shadows: CGFloat = 0, highlights: CGFloat = 0
    var color: CGFloat = 0, warmth: CGFloat = 0
    var sharp: CGFloat = 0

    static let all: [WritableKeyPath<Tone, CGFloat>] = [\.light, \.contrast, \.shadows, \.highlights, \.color, \.warmth, \.sharp]
    var plain: Bool { self == Tone() }
    /// 색만 바꾸고 또렷하게는 뺀 것. 줄이거나 흐린 그림에 쓴다.
    var flat: Tone { var t = self; t.sharp = 0; return t }

    func mix(_ to: Tone, _ f: CGFloat) -> Tone {
        var t = self
        for k in Self.all { t[keyPath: k] += (to[keyPath: k] - t[keyPath: k]) * f }
        return t
    }
    /// 파일에서 읽은 값을 쓸 수 있게 고친다.
    var checked: Tone {
        var t = self
        for k in Self.all { let v = t[keyPath: k]; t[keyPath: k] = v.isFinite ? min(1, max(k == \.sharp ? 0 : -1, v)) : 0 }
        return t
    }

    init(light: CGFloat = 0, contrast: CGFloat = 0, shadows: CGFloat = 0, highlights: CGFloat = 0, color: CGFloat = 0, warmth: CGFloat = 0, sharp: CGFloat = 0) {
        self.light = light; self.contrast = contrast; self.shadows = shadows; self.highlights = highlights; self.color = color; self.warmth = warmth; self.sharp = sharp
    }
    private enum Key: String, CodingKey { case light, contrast, shadows, highlights, color, warmth, sharp }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        func get(_ k: Key) throws -> CGFloat { try c.decodeIfPresent(CGFloat.self, forKey: k) ?? 0 }
        self.init(light: try get(.light), contrast: try get(.contrast), shadows: try get(.shadows), highlights: try get(.highlights), color: try get(.color), warmth: try get(.warmth), sharp: try get(.sharp))
    }

    // MARK: 색 셈

    /// 빛깔 하나의 밝기를 바꾼다. 검정과 하양은 되도록 제자리에 두어 밝혀도 날아가지 않는다. c는 0 빨강, 1 초록, 2 파랑.
    func curve(_ x: Float, _ c: Int) -> Float {
        let w = Float(warmth), gain: Float = w >= 0 ? [1 + 0.10 * w, 1 + 0.01 * w, 1 - 0.18 * w][c] : [1 + 0.15 * w, 1 + 0.02 * w, 1 - 0.10 * w][c]
        var v = min(1, max(0, x * gain))
        if light != 0 { v = pow(v, exp2(-Float(light) * 0.8)) }
        let k = Float(contrast)
        if k > 0 { let p = exp2(k * 0.9); v = v < 0.5 ? 0.5 * pow(2 * v, p) : 1 - 0.5 * pow(2 * (1 - v), p) } else if k < 0 { v = 0.5 + (v - 0.5) * (1 + k * 0.5) }
        let s = Float(shadows), h = Float(highlights), u = 1 - v
        let up = s * (s > 0 ? 1.6 : 0.9) * v * u * u * u, down = h * (h > 0 ? 0.9 : 1.6) * u * v * v * v
        return min(1, max(0, v + up + down))
    }
    /// 색을 진하게 할 때 이미 진한 색은 덜 건드린다.
    func tint(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        let c = Float(color)
        guard c != 0 else { return (r, g, b) }
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b, k = c < 0 ? 1 + c : 1 + c * (1 - 0.65 * (max(r, g, b) - min(r, g, b)))
        func at(_ v: Float) -> Float { min(1, max(0, y + (v - y) * k)) }
        return (at(r), at(g), at(b))
    }
    func apply(_ c: CGColor) -> CGColor {
        guard !flat.plain, let s = NSColor(cgColor: c)?.usingColorSpace(.sRGB) else { return c }
        let t = tint(curve(Float(s.redComponent), 0), curve(Float(s.greenComponent), 1), curve(Float(s.blueComponent), 2))
        return CGColor(srgbRed: CGFloat(t.0), green: CGFloat(t.1), blue: CGFloat(t.2), alpha: s.alphaComponent)
    }

    private static let side = 33, context = CIContext(options: [.cacheIntermediates: false])
    private var cube: Data {
        let n = Self.side, line = (0..<3).map { c in (0..<n).map { curve(Float($0) / Float(n - 1), c) } }
        var out = [Float](); out.reserveCapacity(n * n * n * 4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let t = tint(line[0][r], line[1][g], line[2][b])
            out.append(t.0); out.append(t.1); out.append(t.2); out.append(1)
        } } }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    /// 빛과 색을 입힌 새 이미지. 색 공간과 투명한 곳은 그대로다.
    func render(_ image: CGImage) -> CGImage {
        let rgb = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let from = CIImage(cgImage: image)
        var i = from
        if !flat.plain {
            i = i.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": Self.side, "inputCubeData": cube, "inputColorSpace": rgb])
        }
        if sharp > 0 {
            i = i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.6, kCIInputIntensityKey: sharp * 1.1]).cropped(to: from.extent)
        }
        return Self.context.createCGImage(i, from: from.extent, format: image.bitsPerComponent > 8 ? .RGBA16 : .RGBA8, colorSpace: rgb, deferred: false) ?? image
    }

    // MARK: 느낌

    static let looks: [(name: String, tone: Tone)] = [
        (L("원본"), Tone()),
        (L("선명하게"), Tone(contrast: 0.2, shadows: 0.1, color: 0.4, sharp: 0.2)),
        (L("은은하게"), Tone(light: 0.1, contrast: -0.35, shadows: 0.15, color: -0.2)),
        (L("따뜻하게"), Tone(light: 0.05, contrast: 0.05, color: 0.12, warmth: 0.5)),
        (L("차갑게"), Tone(contrast: 0.08, color: 0.05, warmth: -0.5)),
        (L("흑백"), Tone(contrast: 0.2, color: -1)),
    ]

    /// 사진을 살펴 어울리는 값을 고른다. 이미 잘 맞거나 화면 캡처처럼 한 가지 색이 넓으면 nil.
    static func auto(_ image: CGImage) -> Tone? {
        guard let small = Renderer.shrunk(image, to: 160), let c = Renderer.bitmap(small.width, small.height) else { return nil }
        c.draw(small, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        var luma: [Float] = [], bins: [Int: Int] = [:], sat: Float = 0, red: Float = 0, blue: Float = 0, grays: Float = 0
        for y in 0..<small.height { for x in 0..<small.width {
            let p = d + y * c.bytesPerRow + x * 4
            guard p[3] > 250 else { continue }
            let r = Float(p[0]) / 255, g = Float(p[1]) / 255, b = Float(p[2]) / 255, s = max(r, g, b) - min(r, g, b)
            luma.append(0.2126 * r + 0.7152 * g + 0.0722 * b); sat += s
            bins[Int(p[0] >> 3) << 10 | Int(p[1] >> 3) << 5 | Int(p[2] >> 3), default: 0] += 1
            if s < 0.22, max(r, g, b) > 0.15 { red += r - g; blue += b - g; grays += 1 }
        } }
        guard luma.count > 200, bins.values.max()! * 4 < luma.count else { return nil }
        luma.sort()
        let n = Float(luma.count)
        func at(_ f: Float) -> Float { luma[min(luma.count - 1, Int(f * n))] }
        var t = Tone()
        // 가운데 밝기를 목표 쪽으로 반쯤 옮긴다. 밤 풍경이 낮처럼 되지 않게 끝까지 가지 않는다.
        let middle = min(0.95, max(0.03, at(0.5))), want: Float = 0.46
        let need = -log2(log(want) / log(middle)) / 0.8
        if abs(need) > 0.15 { t.light = CGFloat(min(0.5, max(-0.3, need * 0.55))) }
        let range = at(0.99) - at(0.01)
        if range < 0.88 { t.contrast = CGFloat(min(0.5, (0.94 - range) * 0.85)) }
        let dark = Float(luma.filter { $0 < 0.12 }.count) / n, bright = Float(luma.filter { $0 > 0.92 }.count) / n
        if dark > 0.18 { t.shadows = CGFloat(min(0.5, dark)) }
        if bright > 0.12 { t.highlights = -CGFloat(min(0.5, bright * 1.5)) }
        // 색이 없어야 할 곳이 한쪽으로 물들었으면 반대로 조금 돌린다.
        if grays > n * 0.1 { let lean = (red - blue) / grays; if abs(lean) > 0.03 { t.warmth = CGFloat(min(0.35, max(-0.35, -lean * 2.2))) } }
        let mean = sat / n
        if mean > 0.04, mean < 0.24 { t.color = CGFloat(min(0.25, (0.28 - mean) * 1.2)) }
        for k in all { t[keyPath: k] = (t[keyPath: k] * 100).rounded() / 100 }
        return t.plain ? nil : t
    }
}

extension Drawing {
    /// 원본의 색 그대로인 그림. 글자나 개인정보를 찾을 때처럼 보정과 상관없는 일에 쓴다.
    var untoned: Drawing { var d = self; d.tone = Tone(); return d }
}

extension Mark {
    /// 이미지 속 글을 고쳐 쓴 것은 이미지의 일부라 함께 색이 바뀐다.
    func inked(_ t: Tone) -> Mark {
        guard patch != nil, !t.flat.plain else { return self }
        var m = self
        m.color = t.apply(color)
        return m
    }
}

/// 색을 입힌 이미지. 같은 원본에서 가장 최근 둘만 둔다. 하나는 지금 것, 하나는 되돌리거나 견줄 때 쓸 것이다.
struct TonedImage { let source: CGImage, tone: Tone, image: CGImage }

extension Renderer {
    func toned(_ image: CGImage, _ tone: Tone) -> CGImage {
        if tone.plain { return image }
        if let i = tones.firstIndex(where: { $0.source === image && $0.tone == tone }) { let hit = tones.remove(at: i); tones.append(hit); return hit.image }
        return keepTone(TonedImage(source: image, tone: tone, image: tone.render(image)))
    }
    @discardableResult private func keepTone(_ made: TonedImage) -> CGImage {
        let image = made.source
        if let old = tones.lastIndex(where: { $0.source === image }), let older = tones[..<old].lastIndex(where: { $0.source === image }) { tones.remove(at: older) }
        tones.append(made)
        if tones.count > 16 { tones.removeFirst() }
        return made.image
    }
    /// 원본 크기의 이미지에 뒤에서 색을 입혀 둔다. 다 되면 부른다.
    func prepareTone(_ d: Drawing, done: @escaping () -> Void) {
        let t = d.tone, all = ([base(d)] + d.marks.filter { $0.tool == .image }.compactMap(\.picture)).filter { i in !tones.contains { $0.source === i && $0.tone == t } }
        guard !t.plain, !all.isEmpty else { done(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let made = all.map { TonedImage(source: $0, tone: t, image: t.render($0)) }
            DispatchQueue.main.async { [weak self] in for m in made { self?.keepTone(m) }; done() }
        }
    }
    /// 보정을 바꾸는 동안에는 화면에 보이는 크기로 줄여 둔 사본에 입혀 손을 바로 따라간다. width는 화면에서 차지하는 화소.
    func tuned(_ image: CGImage, width: CGFloat) -> CGImage {
        let w = Int(width.rounded(.up))
        guard width < CGFloat(image.width) * 0.8, w > 0 else { return image }
        if let made = copies.last(where: { $0.source === image && $0.image.width == w }) { return made.image }
        guard let c = Self.bitmap(w, max(1, Int((width * CGFloat(image.height) / CGFloat(image.width)).rounded()))) else { return image }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        guard let made = c.makeImage() else { return image }
        if copies.filter({ $0.source === image }).count > 1, let old = copies.firstIndex(where: { $0.source === image }) { copies.remove(at: old) }   // 돋보기는 다른 크기를 함께 쓴다.
        copies.append(TonedImage(source: image, tone: Tone(), image: made))
        if copies.count > 8 { copies.removeFirst() }
        return made
    }
    /// 느낌마다의 작은 그림. 지금 자른 곳의 가운데를 보여 준다.
    func look(_ d: Drawing, _ i: Int, size: CGSize) -> CGImage? {
        let content = contentRect(d), key = "look \(i) \(content) \(paperKey(d))"
        if let t = thumbs[key] { return t }
        let k = max(size.width / content.width, size.height / content.height), w = size.width / k, h = size.height / k
        guard let small = paperImage(d.untoned, CGRect(x: content.midX - w / 2, y: content.midY - h / 2, width: w, height: h), Int(size.width * 2), Int(size.height * 2)) else { return nil }
        if thumbs.count > 80 { thumbs = [:] }
        for (j, l) in Tone.looks.enumerated() { thumbs["look \(j) \(content) \(paperKey(d))"] = l.tone.flat.plain ? small : l.tone.flat.render(small) }
        return thumbs[key]
    }
    /// 이미지에서 뽑은 색. 보정한 이미지에서는 보정한 색으로 뽑는다.
    func tints(_ d: Drawing) -> [CGColor] {
        if d.tone.plain { return autoColors }
        if let t = tint, t.tone == d.tone { return t.colors }
        let made = Self.dominant(d.tone.flat.render(mini(base)))
        tint = (d.tone, made)
        return made
    }
}
