import AppKit
import CoreImage

/// 배경과 이미지 놓는 방식. 프리셋은 이것만 저장한다.
struct Stage: Codable, Equatable {
    var backdrop: Int?
    var solidColor: [CGFloat] = [0.90, 0.92, 0.95, 1]
    /// 배경 사진의 이름(PictureStore).
    var picture: String?
    var blur: CGFloat = 0
    /// 여백은 긴 변, 모서리는 짧은 변에 대한 비율.
    var padding: CGFloat = 0.07
    var corner: CGFloat = 0.02
    var shadow: CGFloat = 0.45
    /// 이미지 가장자리 색으로 둘레를 넓히는 정도.
    var inset: CGFloat = 0
    /// 내용 둘레의 빈 곳을 네 방향 똑같이 맞춘다.
    var balance = false
    /// 가로÷세로. nil이면 이미지에 맞춘다.
    var ratio: CGFloat?
    /// 왼쪽 위부터 0~8. 4는 가운데.
    var align = 4
    /// 영상에서만 쓴다. 정한 비율을 영상으로 꽉 채우고 넘치는 곳을 자른다.
    var fills: Bool?

    static let picked = 101, selfBlur = 102, autoColor = 103

    /// 배경 그림이 같은지. 놓는 방식은 보지 않는다.
    func sameFill(_ o: Stage) -> Bool {
        backdrop == o.backdrop && (backdrop != Drawing.solid || solidColor == o.solidColor)
            && (backdrop != Self.picked || picture == o.picture && blur == o.blur)
    }
    /// 범위를 벗어난 값을 고친다. 숫자가 아니면 nil.
    func checked() -> Stage? {
        let numbers = [padding, corner, shadow, blur, inset, ratio ?? 1] + solidColor
        guard solidColor.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }) else { return nil }
        func keep(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(high, max(low, v)) }
        var s = self
        s.solidColor = solidColor.map { keep($0, 0, 1) }
        s.padding = keep(padding, 0, 0.3); s.corner = keep(corner, 0, 0.5); s.shadow = keep(shadow, 0, 1)
        s.blur = keep(blur, 0, 1); s.inset = keep(inset, 0, 0.2); s.ratio = ratio.map { keep($0, 0.2, 5) }
        if !(0...8).contains(align) { s.align = 4 }
        if let p = picture, !PictureStore.valid(p) { s.picture = nil }
        if let b = backdrop, !Drawing.backdrops.indices.contains(b), ![Drawing.solid, Self.picked, Self.selfBlur, Self.autoColor].contains(b) { s.backdrop = nil }
        if s.backdrop == Self.picked, s.picture == nil { s.backdrop = nil }
        return s
    }
}

/// 배경 위에 이미지가 놓이는 자리. 움직이는 동안에는 두 자리 사이를 잇는다.
struct Layout: Equatable {
    var out: CGRect
    /// 둘레를 넓히거나 줄인 이미지 판.
    var card: CGRect
    /// 왼쪽 아래, 오른쪽 아래, 오른쪽 위, 왼쪽 위 모서리의 반지름.
    var radii: [CGFloat] = [0, 0, 0, 0]
    var shadow: CGFloat = 0
    /// 그림자가 번지는 폭. 이미지의 짧은 변에 대한 비율.
    static let shadowSize: CGFloat = 0.06

    func toward(_ t: Layout, _ f: CGFloat) -> Layout {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * f }
        func mix(_ a: CGRect, _ b: CGRect) -> CGRect { CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height)) }
        return Layout(out: mix(out, t.out), card: mix(card, t.card), radii: zip(radii, t.radii).map { mix($0, $1) }, shadow: mix(shadow, t.shadow))
    }
    func near(_ t: Layout, _ d: CGFloat) -> Bool {
        func gap(_ a: CGRect, _ b: CGRect) -> CGFloat { max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) }
        return max(gap(out, t.out), gap(card, t.card)) < d && abs(shadow - t.shadow) < 0.01 && zip(radii, t.radii).allSatisfy { abs($0 - $1) < d }
    }
    var cardPath: CGPath {
        let p = CGMutablePath(), c = card, r = radii.map { min($0, c.width / 2, c.height / 2) }
        guard r.contains(where: { $0 > 0 }) else { p.addRect(c); return p }
        p.move(to: CGPoint(x: c.midX, y: c.minY))
        p.addArc(tangent1End: CGPoint(x: c.maxX, y: c.minY), tangent2End: CGPoint(x: c.maxX, y: c.maxY), radius: r[1])
        p.addArc(tangent1End: CGPoint(x: c.maxX, y: c.maxY), tangent2End: CGPoint(x: c.minX, y: c.maxY), radius: r[2])
        p.addArc(tangent1End: CGPoint(x: c.minX, y: c.maxY), tangent2End: CGPoint(x: c.minX, y: c.minY), radius: r[3])
        p.addArc(tangent1End: CGPoint(x: c.minX, y: c.minY), tangent2End: CGPoint(x: c.maxX, y: c.minY), radius: r[0])
        p.closeSubpath()
        return p
    }
}

/// 이미지 둘레를 살펴본 결과.
struct Edge {
    var color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// 가장자리가 한 가지 색이라 넓히거나 줄여도 자연스러운지.
    var uniform = false
    /// 창 캡처처럼 모서리가 투명한지. 이런 이미지는 스스로 모양이 있어 자르거나 채우지 않는다.
    var transparent = false
    /// 빈 둘레를 뺀 내용의 자리(이미지 좌표).
    var inner = CGRect.zero
}

extension Renderer {
    /// 둘레의 모양은 원본에서 살피고 색만 보정을 따른다. 그래서 보정하는 동안 이미지가 움직이지 않는다.
    func edge(_ content: CGRect, _ d: Drawing) -> Edge {
        var e = rawEdge(content, d.untoned)
        if !d.tone.plain { e.color = d.tone.apply(e.color) }
        return e
    }
    private func rawEdge(_ content: CGRect, _ d: Drawing) -> Edge {
        let key = "\(liveKey)\(content) \(paperKey(d))"
        if let e = edges[key] { return e }
        let e = findEdge(content, d)
        if edges.count > 20 { edges = [:] }
        edges[key] = e
        return e
    }
    private func findEdge(_ content: CGRect, _ drawing: Drawing) -> Edge {
        let k = min(1, (live ? 300 : 1200) / max(content.width, content.height, 1)), w = max(1, Int(content.width * k)), h = max(1, Int(content.height * k))
        guard w > 3, h > 3, let c = Self.bitmap(w, h) else { return Edge(inner: content) }
        c.interpolationQuality = .high
        c.scaleBy(x: CGFloat(w) / content.width, y: CGFloat(h) / content.height)
        c.translateBy(x: -content.minX, y: -content.minY)
        paintPaper(drawing, in: c, small: live)
        let d = c.data!.assumingMemoryBound(to: UInt8.self), row = c.bytesPerRow
        func at(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt8> { d + (h - 1 - y) * row + x * 4 }
        var out = Edge(inner: content)
        out.transparent = [at(0, 0), at(w - 1, 0), at(0, h - 1), at(w - 1, h - 1)].contains { $0[3] < 128 }
        // 둘레에서 가장 흔한 색
        let border = (0..<w).flatMap { [($0, 0), ($0, h - 1)] } + (0..<h).flatMap { [(0, $0), (w - 1, $0)] }
        var bins: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        for (x, y) in border {
            let p = at(x, y), key = Int(p[0] >> 4) << 8 | Int(p[1] >> 4) << 4 | Int(p[2] >> 4)
            let v = bins[key] ?? (0, 0, 0, 0)
            bins[key] = (v.n + 1, v.r + Int(p[0]), v.g + Int(p[1]), v.b + Int(p[2]))
        }
        let top = bins.values.max { $0.n < $1.n }!, r = top.r / top.n, g = top.g / top.n, b = top.b / top.n
        out.color = CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        func blank(_ x: Int, _ y: Int) -> Bool { let p = at(x, y); return abs(Int(p[0]) - r) <= 14 && abs(Int(p[1]) - g) <= 14 && abs(Int(p[2]) - b) <= 14 }
        out.uniform = !out.transparent && border.filter { blank($0.0, $0.1) }.count * 100 >= border.count * 85
        guard out.uniform else { return out }
        let rows = (0..<h).filter { y in (0..<w).contains { !blank($0, y) } }
        guard let low = rows.first, let high = rows.last else { return out }
        let columns = (0..<w).filter { x in (low...high).contains { !blank(x, $0) } }
        guard let left = columns.first, let right = columns.last else { return out }
        out.inner = CGRect(x: content.minX + CGFloat(left) / k, y: content.minY + CGFloat(low) / k, width: CGFloat(right - left + 1) / k, height: CGFloat(high - low + 1) / k).intersection(content)
        return out
    }
    static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    func layout(_ d: Drawing) -> Layout {
        let content = contentRect(d)
        guard d.stage.backdrop != nil else { return Layout(out: content, card: content) }
        if d.stage.fills == true, let r = d.stage.ratio { return filled(content, d.stage, r) }
        let s = d.stage, e = s.balance || s.inset > 0 ? edge(content, d) : nil
        var card = content
        if s.balance, let e, e.uniform {
            // 빈 곳에 그린 표시도 내용으로 친다.
            let inner = d.marks.filter { $0.tool != .image }.reduce(e.inner) { r, m in let b = m.bounds.intersection(content); return b.isNull ? r : r.union(b) }
            let gaps = [inner.minX - content.minX, content.maxX - inner.maxX, inner.minY - content.minY, content.maxY - inner.maxY]
            let gap = max(gaps.min()!, max(content.width, content.height) * 0.025)
            card = inner.insetBy(dx: -gap, dy: -gap)
        }
        if e?.transparent != true { let i = max(card.width, card.height) * s.inset; card = card.insetBy(dx: -i, dy: -i) }
        card = CGRect(x: card.minX.rounded(), y: card.minY.rounded(), width: card.width.rounded(), height: card.height.rounded())
        let pad = (max(card.width, card.height) * s.padding).rounded()
        var size = CGSize(width: card.width + pad * 2, height: card.height + pad * 2)
        if let r = s.ratio { if size.width / size.height < r { size.width = (size.height * r).rounded() } else { size.height = (size.width / r).rounded() } }
        let column = s.align % 3, line = s.align / 3
        let left = ((size.width - card.width) * CGFloat(column) / 2).rounded(), bottom = ((size.height - card.height) * CGFloat(2 - line) / 2).rounded()
        let r = min(card.width, card.height) * s.corner
        // 끝에 붙은 쪽은 화면 밖에서 이어지는 것처럼 각지게 둔다.
        return Layout(out: CGRect(x: card.minX - left, y: card.minY - bottom, width: size.width, height: size.height), card: card,
                      radii: [column == 0 || line == 2 ? 0 : r, column == 2 || line == 2 ? 0 : r, column == 2 || line == 0 ? 0 : r, column == 0 || line == 0 ? 0 : r], shadow: s.shadow)
    }

    /// 비율 r의 틀을 꽉 채울 때의 자리. 판은 원본 화소 그대로 두어 글자가 흐려지지 않는다.
    private func filled(_ content: CGRect, _ s: Stage, _ r: CGFloat) -> Layout {
        // 틀의 짧은 변을 1로 놓고 여백을 뺀 판의 비율을 구한다.
        let frame = r < 1 ? CGSize(width: 1, height: 1 / r) : CGSize(width: r, height: 1), pad = s.padding, a = (frame.width - pad * 2) / (frame.height - pad * 2)
        let w = min(content.width, content.height * a).rounded(), h = min(content.height, content.width / a).rounded(), k = w / (frame.width - pad * 2)
        let card = CGRect(x: (content.midX - w / 2).rounded(), y: (content.midY - h / 2).rounded(), width: w, height: h)
        let gap = (pad * k).rounded(), corner = min(w, h) * s.corner
        return Layout(out: card.insetBy(dx: -gap, dy: -gap), card: card, radii: Array(repeating: corner, count: 4), shadow: s.shadow)
    }

    /// 배경만 작게. whole이면 지금 이미지를 올린 모습까지.
    func thumb(_ drawing: Drawing, _ stage: Stage, size: CGSize, whole: Bool) -> CGImage? {
        var d = drawing
        d.marks.removeAll { $0.tool != .image }
        d.stage = stage
        let content = "\(contentRect(d)) \(paperKey(d)) \(d.tone.plain ? "" : "\(d.tone)")"
        let key = whole ? "\(stage) \(content)" : "\(stage.backdrop ?? -1) \(stage.picture ?? "") \(stage.solidColor) \([Stage.selfBlur, Stage.autoColor].contains(stage.backdrop) ? "\(content)" : "")"
        if let t = thumbs[key] { return t }
        // 보관하는 그림이라 끄는 도중에 만들더라도 제대로 만든다.
        let was = live
        live = false
        defer { live = was }
        guard let c = Renderer.bitmap(Int(size.width * 2), Int(size.height * 2)) else { return nil }
        let r = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2)
        if whole {
            let o = outputRect(d), k = min(r.width / o.width, r.height / o.height)
            c.translateBy(x: r.midX - o.midX * k, y: r.midY - o.midY * k); c.scaleBy(x: k, y: k)
            draw(d, in: c)
        } else {
            var s = stage
            s.blur = 0
            fill(s, of: d, in: r, c)
        }
        if thumbs.count > 80 { thumbs = [:] }
        thumbs[key] = c.makeImage()
        return thumbs[key]
    }

    /// 배경을 rect에 채운다.
    func fill(_ s: Stage, of d: Drawing, in rect: CGRect, _ ctx: CGContext) {
        guard let i = s.backdrop else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        if i == Stage.picked || i == Stage.selfBlur, let image = picture(s, of: d) {
            let k = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height)), w = CGFloat(image.width) * k, h = CGFloat(image.height) * k
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
            return
        }
        let colors = i == Stage.autoColor ? tints(d) : Drawing.colors(i, solid: s.solidColor)
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    }
    func picture(_ s: Stage, of d: Drawing) -> CGImage? {
        if s.backdrop == Stage.selfBlur {
            let content = contentRect(d), key = "\(liveKey)self \(content) \(paperKey(d))", k = min(1, 240 / max(content.width, content.height))
            if let made = blurred[key] { return toned(made, d.tone.flat) }
            // 글자를 알아볼 수 없을 만큼 줄인 뒤 흐린다.
            guard let part = paperImage(d.untoned, content, max(1, Int(content.width * k)), max(1, Int(content.height * k))) else { return nil }
            return keep(key, Self.blur(part, size: 240, radius: 14)).map { toned($0, d.tone.flat) }
        }
        guard let name = s.picture, let image = PictureStore.image(name) else { return nil }
        let level = Int((s.blur * 20).rounded())
        guard level > 0 else { return image }
        let key = "\(name) \(level)"
        return blurred[key] ?? keep(key, Self.blur(image, size: 900, radius: CGFloat(level) * 2.2))
    }
    private func keep(_ key: String, _ image: CGImage?) -> CGImage? {
        if blurred.count > 24 { blurred = [:] }
        blurred[key] = image
        return image
    }
    private static let filters = CIContext()
    static func blur(_ image: CGImage, size: CGFloat, radius: CGFloat) -> CGImage? {
        guard let small = shrunk(image, to: size) else { return nil }
        let i = CIImage(cgImage: small)
        return filters.createCGImage(i.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: i.extent), from: i.extent)
    }
    static func shrunk(_ image: CGImage, to size: CGFloat) -> CGImage? {
        let k = min(1, size / CGFloat(max(image.width, image.height))), w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let c = bitmap(w, h) else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    /// 이미지에서 두드러진 색으로 만든 그라데이션. 색이 거의 없으면 차분한 회청색.
    static func dominant(_ image: CGImage) -> [CGColor] {
        let n = 48, plain = [CGColor(srgbRed: 0.35, green: 0.41, blue: 0.51, alpha: 1), CGColor(srgbRed: 0.67, green: 0.72, blue: 0.80, alpha: 1)]
        guard let c = bitmap(n, n) else { return plain }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        var bins = [(weight: CGFloat, x: CGFloat, y: CGFloat)](repeating: (0, 0, 0), count: 12)
        for y in 0..<n { for x in 0..<n {
            let p = d + y * c.bytesPerRow + x * 4, r = CGFloat(p[0]) / 255, g = CGFloat(p[1]) / 255, b = CGFloat(p[2]) / 255
            let high = max(r, g, b), low = min(r, g, b), range = high - low
            guard high > 0.15, range > 0.08 else { continue }
            var hue = high == r ? (g - b) / range : high == g ? 2 + (b - r) / range : 4 + (r - g) / range
            hue = (hue / 6).truncatingRemainder(dividingBy: 1); if hue < 0 { hue += 1 }
            let i = min(11, Int(hue * 12)), w = range * high
            bins[i].weight += w; bins[i].x += cos(hue * 2 * .pi) * w; bins[i].y += sin(hue * 2 * .pi) * w
        } }
        func hue(_ i: Int) -> CGFloat { let a = atan2(bins[i].y, bins[i].x) / (2 * .pi); return a < 0 ? a + 1 : a }
        let order = bins.indices.sorted { bins[$0].weight > bins[$1].weight }
        guard bins[order[0]].weight > CGFloat(n * n) * 0.004 else { return plain }
        let first = hue(order[0]), other = order.dropFirst().first { bins[$0].weight > bins[order[0]].weight * 0.25 && min(abs(hue($0) - first), 1 - abs(hue($0) - first)) > 0.08 }
        let second = other.map(hue) ?? (first + 0.09).truncatingRemainder(dividingBy: 1)
        func color(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> CGColor { NSColor(hue: h, saturation: s, brightness: b, alpha: 1).usingColorSpace(.sRGB)!.cgColor }
        return [color(first, 0.62, 0.82), color(second, 0.45, 0.95)]
    }

    /// 화면이 놓일 자리를 뚫어 둔 배경. 움직이는 화면 위에 덮으면 둥근 모서리와 그림자까지 한 번에 된다.
    /// opens면 크기가 다른 영상이 나올 때 그 모양대로 다시 뚫을 수 있게 한다.
    func plate(_ stage: Stage, size: CGSize, space: CGColorSpace, crop: CGRect? = nil, opens: Bool = false) -> Plate? {
        guard stage.backdrop != nil else { return nil }
        var d = Drawing(); d.stage = stage; d.crop = crop
        let l = layout(d), near = min(size.width / l.out.width, size.height / l.out.height)
        // 짝수로 맞추느라 한두 화소 줄었을 뿐이면 화면은 원래 크기 그대로 둔다. 다시 줄이면 글자가 흐려진다.
        let k = near > 0.998 && near < 1 ? 1 : near, w = min(size.width, (l.card.width * k).rounded()), h = min(size.height, (l.card.height * k).rounded())
        func place(_ gap: CGFloat, _ all: CGFloat, _ room: CGFloat) -> CGFloat { all > 0 ? (room * gap / all).rounded() : 0 }
        var p = Layout(out: CGRect(origin: .zero, size: size), card: .zero, radii: l.radii.map { $0 * k }, shadow: l.shadow)
        p.card = CGRect(x: place(l.card.minX - l.out.minX, l.out.width - l.card.width, size.width - w), y: place(l.card.minY - l.out.minY, l.out.height - l.card.height, size.height - h), width: w, height: h)
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        fill(stage, of: d, in: p.out, c)
        let ground = opens ? c.makeImage().map { Plate.Ground(image: $0, layout: p) } : nil
        Plate.punch(p, c)
        return c.makeImage().map { Plate(image: $0, size: size, card: p.card, ground: ground) }
    }
}

/// 자리를 뚫어 둔 배경과 그 자리(왼쪽 아래 기준 화소).
struct Plate: @unchecked Sendable {
    let image: CGImage, size: CGSize, card: CGRect
    /// 뚫기 전의 배경.
    var ground: Ground?
    final class Ground: @unchecked Sendable {
        let image: CGImage, layout: Layout
        private let lock = NSLock()
        private var last: (hole: CGRect, image: CGImage)?
        init(image: CGImage, layout: Layout) { self.image = image; self.layout = layout }
        /// 화면이 hole(판 안의 0~1, 왼쪽 위 기준)만 차지할 때의 배경. 그림자와 둥근 모서리도 그 모양을 따른다.
        func cut(_ hole: CGRect) -> CGImage? {
            lock.lock(); defer { lock.unlock() }
            if let l = last, l.hole == hole { return l.image }
            guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            var p = layout; p.card = Plate.place(hole, in: layout.card)
            Plate.punch(p, c)
            guard let made = c.makeImage() else { return nil }
            last = (hole, made); return made
        }
    }
    /// 가장자리는 화소에 맞춘다. 배경과 화면 사이에 검은 금이 비치지 않는다.
    static func place(_ hole: CGRect, in card: CGRect) -> CGRect {
        let l = (card.minX + hole.minX * card.width).rounded(.up), r = (card.minX + hole.maxX * card.width).rounded(.down), b = (card.maxY - hole.maxY * card.height).rounded(.up), t = (card.maxY - hole.minY * card.height).rounded(.down)
        return CGRect(x: l, y: b, width: max(1, r - l), height: max(1, t - b))
    }
    fileprivate static func punch(_ p: Layout, _ c: CGContext) {
        c.saveGState()
        c.setShadow(offset: .zero, blur: min(p.card.width, p.card.height) * Layout.shadowSize, color: CGColor(gray: 0, alpha: p.shadow))
        c.addPath(p.cardPath); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath()
        c.restoreGState()
        c.setBlendMode(.clear); c.addPath(p.cardPath); c.fillPath()
    }
    /// 배경 없이 화면만 바로 세워 놓을 때 쓴다.
    static func clear(_ size: CGSize) -> Plate? { Renderer.bitmap(1, 1)?.makeImage().map { Plate(image: $0, size: size, card: CGRect(origin: .zero, size: size)) } }
}
