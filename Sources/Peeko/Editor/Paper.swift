import AppKit
import ImageIO

/// 편집 중에 넣은 이미지. 내용은 바뀌지 않으므로 표시끼리 나눠 갖고, 같은지는 이름으로 본다.
final class Insert: Equatable {
    let id: String, image: CGImage
    /// 넣은 이미지의 화면 배율. 레티나 캡처는 2.
    let scale: CGFloat
    private(set) lazy var png = Project.png(image)
    init(id: String = UUID().uuidString, image: CGImage, scale: CGFloat) { self.id = id; self.image = image; self.scale = scale }
    static func == (a: Insert, b: Insert) -> Bool { a.id == b.id }
    private var turns: [Turn: CGImage] = [:]
    func turned(_ t: Turn) -> CGImage {
        if t == .none { return image }
        if let made = turns[t] { return made }
        let made = t.apply(image)
        turns[t] = made
        return made
    }

    static let maxSide = 16384
    /// 사진에 적힌 방향까지 맞춰 읽는다.
    static func load(_ source: CGImageSource?) -> Insert? {
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary) else { return nil }
        let dpi = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return Insert(image: image, scale: dpi.isFinite ? min(4, max(1, (dpi / 72).rounded())) : 1)
    }
    static func load(_ url: URL) -> Insert? { load(CGImageSourceCreateWithURL(url as CFURL, nil)) }
    static func load(_ data: Data) -> Insert? { load(CGImageSourceCreateWithData(data as CFData, nil)) }
}

/// 이미지를 붙이는 쪽. over는 위에 얹기.
enum Side: CaseIterable { case left, right, top, bottom, over
    var name: String { switch self { case .left: L("왼쪽에 붙이기"); case .right: L("오른쪽에 붙이기"); case .top: L("위에 붙이기"); case .bottom: L("아래에 붙이기"); case .over: L("위에 얹기") } }
}

/// 원본과 넣은 이미지를 합친 종이. 표시, 자르기, 배경은 모두 이 종이를 기준으로 한다.
extension Renderer {
    static let maxInserts = 30
    /// 원본에서 쓰는 부분.
    func baseRect(_ d: Drawing) -> CGRect {
        let full = full(d)
        guard let c = d.cut?.intersection(full), !c.isNull, c.width >= 1, c.height >= 1 else { return full }
        return c
    }
    func paper(_ d: Drawing) -> CGRect {
        let inserts = d.marks.filter { $0.tool == .image }
        return inserts.isEmpty ? baseRect(d) : inserts.reduce(baseRect(d)) { $0.union($1.rect) }.integral
    }
    /// 종이의 모양이 같으면 같은 글자. 계산해 둔 결과를 다시 쓰는 데 쓴다.
    func paperKey(_ d: Drawing) -> String {
        let inserts = d.marks.filter { $0.tool == .image }
        return inserts.isEmpty && d.cut == nil && d.turn == .none && d.tilt == 0 ? "" : "\(d.turn.rawValue) \(d.tilt) \(d.cut?.debugDescription ?? "") \(d.fillsGaps) " + inserts.map { "\($0.insert?.id ?? "") \($0.turn.rawValue) \($0.rect) \($0.part)" }.joined(separator: "|")
    }
    /// 종이를 그린다. 넣은 이미지끼리는 나중에 넣은 것이 위에 온다.
    func paintPaper(_ d: Drawing, in ctx: CGContext, small: Bool = false) {
        let inserts = d.marks.filter { $0.tool == .image }, own = baseRect(d), base = base(d), full = full(d)
        // 끄는 동안 배율이 조금씩 달라져도 같은 사본을 쓰도록, 돌리기 전의 크기로 고른다.
        let image = toned(source(base, full.width, in: ctx, small), d.tone)
        if !inserts.isEmpty, d.fillsGaps { ctx.setFillColor(d.tone.apply(gapColor)); ctx.fill(paper(d)) }
        ctx.saveGState()
        if own != full { ctx.clip(to: own) }
        paintBase(image, d, in: ctx)
        ctx.restoreGState()
        for m in inserts {
            guard let image = m.picture, m.part.width > 0, m.part.height > 0 else { continue }
            let r = m.rect, w = r.width / m.part.width, h = r.height / m.part.height
            ctx.saveGState()
            ctx.clip(to: r)
            ctx.draw(toned(source(image, w, in: ctx, small), d.tone), in: CGRect(x: r.minX - m.part.minX * w, y: r.minY - m.part.minY * h, width: w, height: h))
            ctx.restoreGState()
        }
    }
    /// 그릴 크기에 알맞은 이미지. 색은 줄인 뒤에 입힌다.
    private func source(_ image: CGImage, _ width: CGFloat, in ctx: CGContext, _ small: Bool) -> CGImage {
        if small { return mini(image) }
        return (leaning || tuning && !live) && !exporting ? tuned(image, width: width * hypot(ctx.ctm.a, ctx.ctm.b)) : shown(image, width: width, in: ctx)
    }
    /// 종이의 일부(area)를 w×h 크기로 만든다.
    func paperImage(_ d: Drawing, _ area: CGRect, _ w: Int, _ h: Int) -> CGImage? {
        guard let c = Self.bitmap(w, h) else { return nil }
        c.interpolationQuality = .high
        c.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
        c.translateBy(x: -area.minX, y: -area.minY)
        paintPaper(d, in: c, small: live && max(w, h) <= Self.miniSide)
        return c.makeImage()
    }
}

extension Drawing {
    /// 자른 곳 밖을 완전히 떼어 낸다. 뒤에 이미지를 붙여 종이가 넓어져도 잘라 낸 부분이 다시 드러나지 않는다.
    /// 원본이 모두 잘려 나가 떼어 낼 수 없으면 false.
    @discardableResult mutating func bakeCrop(_ r: Renderer) -> Bool {
        guard let c = crop?.intersection(r.paper(self)), !c.isNull, c.width >= 1, c.height >= 1 else { crop = nil; return true }
        let own = r.baseRect(self).intersection(c)
        guard !own.isNull, own.width >= 1, own.height >= 1 else { return false }
        cut = own
        marks = marks.compactMap { m in
            guard m.tool == .image else { return m }
            let old = m.rect, now = old.intersection(c)
            guard !now.isNull, now.width >= 1, now.height >= 1 else { return nil }
            var m = m
            m.part = CGRect(x: m.part.minX + (now.minX - old.minX) / old.width * m.part.width, y: m.part.minY + (now.minY - old.minY) / old.height * m.part.height,
                            width: now.width / old.width * m.part.width, height: now.height / old.height * m.part.height)
            m.start = now.origin; m.end = CGPoint(x: now.maxX, y: now.maxY)
            return m
        }
        crop = nil
        return true
    }
    /// 겹친 표시 가운데 위에 있는 것. 넣은 이미지는 다른 표시보다 아래에 있다.
    /// 속이 빈 표시의 안쪽은 그 안에 든 표시에 양보한다.
    func top(at p: CGPoint, slack: CGFloat = 6) -> Mark? {
        mark(at: p, slack: slack) ?? marks.last { $0.tool != .image && $0.hit(p, slack: slack) } ?? marks.last { $0.tool == .image && $0.hit(p) }
    }
    /// 그리는 도구로 클릭해서 고를 표시. 넓은 이미지와 속이 빈 표시의 안쪽은 그릴 자리로 남긴다.
    func mark(at p: CGPoint, slack: CGFloat) -> Mark? { marks.last { $0.tool != .image && $0.hit(p, slack: slack, inside: false) } }
}

extension Mark {
    static func image(_ i: Insert, _ r: CGRect) -> Mark {
        var m = Mark(tool: .image, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), width: 1)
        m.insert = i
        return m
    }
    /// 보이는 부분의 원래 화소 크기.
    var pixels: CGSize {
        let s = turn.size(CGSize(width: insert?.image.width ?? 1, height: insert?.image.height ?? 1))
        return CGSize(width: s.width * part.width, height: s.height * part.height)
    }
    var place: CGRect { get { rect } set { start = newValue.origin; end = CGPoint(x: newValue.maxX, y: newValue.maxY) } }
}

@MainActor
extension Editor {
    var paper: CGRect { renderer.paper(drawing) }

    /// size 비율의 이미지를 others 옆에 붙일 자리. 맞닿는 변의 길이를 맞춘다.
    static func beside(_ others: CGRect, _ size: CGSize, _ side: Side, at p: CGPoint? = nil) -> CGRect {
        let k = size.width / size.height
        switch side {
        case .left, .right:
            let w = max(1, (others.height * k).rounded())
            return CGRect(x: side == .right ? others.maxX : others.minX - w, y: others.minY, width: w, height: others.height)
        case .top, .bottom:
            let h = max(1, (others.width / k).rounded())
            return CGRect(x: others.minX, y: side == .top ? others.maxY : others.minY - h, width: others.width, height: h)
        case .over:
            let f = min(1, others.width * 0.5 / size.width, others.height * 0.5 / size.height), w = max(1, (size.width * f).rounded()), h = max(1, (size.height * f).rounded())
            let c = p ?? CGPoint(x: others.midX, y: others.midY)
            return CGRect(x: (c.x - w / 2).rounded(), y: (c.y - h / 2).rounded(), width: w, height: h)
        }
    }
    /// 합친 모양이 정사각형에 가까워지는 쪽.
    static func bestSide(_ others: CGRect, _ size: CGSize) -> Side {
        func long(_ s: Side) -> CGFloat { let u = others.union(beside(others, size, s)); return max(u.width / u.height, u.height / u.width) }
        return long(.right) <= long(.bottom) ? .right : .bottom
    }
    static func fits(_ r: CGRect) -> Bool { r.width <= 30000 && r.height <= 30000 && r.width * r.height <= 200_000_000 }

    /// 이미지를 넣고 고른 상태로 둔다. side가 없으면 어울리는 쪽에 붙인다.
    func insert(_ images: [Insert], _ side: Side? = nil, at p: CGPoint? = nil) {
        guard !images.isEmpty else { HUD.show(L("이미지를 읽을 수 없습니다")); return }
        settleCrop()
        var d = drawing, last: UUID?, all = true
        guard d.bakeCrop(renderer) else { HUD.show(L("자르기를 되돌린 뒤에 이미지를 넣어 주세요")); return }
        for (n, i) in images.enumerated() {
            let own = renderer.paper(d), size = CGSize(width: i.image.width, height: i.image.height)
            let natural = CGSize(width: size.width * scale / i.scale, height: size.height * scale / i.scale)
            let at = p.map { CGPoint(x: $0.x + CGFloat(n) * 24 * scale, y: $0.y - CGFloat(n) * 24 * scale) }
            let r = Self.beside(own, natural, side ?? Self.bestSide(own, natural), at: at)
            guard Self.fits(own.union(r)), d.marks.filter({ $0.tool == .image }).count < Renderer.maxInserts else { all = false; continue }
            let m = Mark.image(i, r)
            d.marks.append(m)
            last = m.id
        }
        if !all { HUD.show(L("너무 커져서 넣지 못한 이미지가 있습니다")) }
        guard let last else { return }
        renderer.warm(d)
        checkpoint()
        drawing = d
        tool = .select
        closePanel()
        selected = last
        refindText()
    }
    /// 고른 이미지를 나머지의 한쪽에 붙인다.
    func attachSelected(_ side: Side) {
        guard let m = selectedMark, m.tool == .image else { return }
        var rest = drawing
        rest.marks.removeAll { $0.id == m.id }
        let r = Self.beside(renderer.paper(rest), m.pixels, side)
        guard Self.fits(renderer.paper(rest).union(r)) else { HUD.show(L("이미지가 너무 커집니다")); return }
        changeSelected { $0.place = r }
    }
    /// 고른 이미지를 화면에서 보던 크기로 되돌린다. 왼쪽 위를 지킨다.
    func resetSelectedSize() {
        guard let m = selectedMark, let i = m.insert else { return }
        let w = (m.pixels.width * scale / i.scale).rounded(), h = (m.pixels.height * scale / i.scale).rounded(), r = CGRect(x: m.rect.minX, y: m.rect.maxY - h, width: w, height: h)
        guard Self.fits(paper.union(r)) else { HUD.show(L("이미지가 너무 커집니다")); return }
        changeSelected { $0.place = r }
    }
    /// 옮기거나 키우는 이미지가 나머지에서 너무 멀어져 종이가 끝없이 넓어지지 않게 한다.
    func reach(for m: Mark) -> CGRect {
        var rest = drawing
        rest.marks.removeAll { $0.id == m.id }
        let r = renderer.paper(rest), gap = max(r.width, r.height) * 0.25
        return r.insetBy(dx: -m.rect.width - gap, dy: -m.rect.height - gap)
    }
}
