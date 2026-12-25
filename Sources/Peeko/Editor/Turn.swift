import AppKit

/// 이미지를 돌리고 뒤집은 상태. 먼저 좌우로 뒤집은 다음 시계 방향으로 돌린다. 원본은 그대로 두고 그릴 때 맞춘다.
struct Turn: RawRepresentable, Hashable, Codable {
    var quarters = 0, mirrored = false
    static let none = Turn(), right = Turn(quarters: 1), left = Turn(quarters: 3), across = Turn(mirrored: true), down = Turn(quarters: 2, mirrored: true)
    init(quarters: Int = 0, mirrored: Bool = false) { self.quarters = ((quarters % 4) + 4) % 4; self.mirrored = mirrored }
    /// 파일에 적는 번호(0~7).
    init?(rawValue: Int) { guard (0..<8).contains(rawValue) else { return nil }; self.init(quarters: rawValue % 4, mirrored: rawValue > 3) }
    var rawValue: Int { quarters + (mirrored ? 4 : 0) }
    /// 가로와 세로가 바뀌는지.
    var swaps: Bool { quarters % 2 == 1 }

    /// 지금 상태에서 next만큼 더 돌린 상태.
    func then(_ next: Turn) -> Turn { Turn(quarters: next.quarters + (next.mirrored ? -quarters : quarters), mirrored: next.mirrored != mirrored) }
    /// 이 상태에서 to가 되려면 더 돌려야 하는 만큼.
    func toward(_ to: Turn) -> Turn { (0..<8).compactMap(Turn.init(rawValue:)).first { then($0) == to }! }
    func size(_ s: CGSize) -> CGSize { swaps ? CGSize(width: s.height, height: s.width) : s }
    /// s 크기의 이미지 좌표(왼쪽 아래 원점)를 돌린 뒤의 좌표로.
    func transform(_ s: CGSize) -> CGAffineTransform {
        var t = mirrored ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: s.width, ty: 0) : .identity, w = s.width, h = s.height
        for _ in 0..<quarters { t = t.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)); (w, h) = (h, w) }
        return t
    }
    /// 화소를 그대로 옮겨 돌린 이미지. 색 공간도 원래대로 둔다.
    func apply(_ image: CGImage) -> CGImage {
        guard self != .none else { return image }
        let s = CGSize(width: image.width, height: image.height), out = size(s)
        func context(_ space: CGColorSpace?) -> CGContext? {
            space.flatMap { CGContext(data: nil, width: Int(out.width), height: Int(out.height), bitsPerComponent: 8, bytesPerRow: 0, space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) }
        }
        guard let c = context(image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? context(CGColorSpace(name: CGColorSpace.sRGB)) else { return image }
        c.interpolationQuality = .none
        c.concatenate(transform(s))
        c.draw(image, in: CGRect(origin: .zero, size: s))
        return c.makeImage() ?? image
    }
}

extension Renderer {
    /// 원본을 돌린 뒤의 이미지와 그 자리.
    func base(_ d: Drawing) -> CGImage { d.turn == .none ? base : turned(d.turn) }
    func full(_ d: Drawing) -> CGRect { CGRect(origin: .zero, size: d.turn.size(full.size)) }
}

extension Mark {
    /// 넣은 이미지를 돌린 모습.
    var picture: CGImage? { insert?.turned(turn) }

    /// 이미지를 따라 자리를 옮긴 표시. 글과 번호는 바로 읽히게 세워 두고 가운데와 꼬리 끝만 따라간다.
    func turned(_ by: Turn, _ t: CGAffineTransform) -> Mark {
        var m = self
        if let patch { m.patch = Patch(rect: patch.rect.applying(t), image: by.apply(patch.image), tilt: by.mirrored ? -patch.tilt : patch.tilt) }
        switch tool {
        case .text where !erased, .counter:
            let from = CGPoint(x: body.midX, y: body.midY), to = from.applying(t), aim = tip.applying(t)
            m.start = CGPoint(x: start.x + to.x - from.x, y: start.y + to.y - from.y)
            if tail != .zero { m.tail = CGPoint(x: aim.x - m.start.x, y: aim.y - m.start.y) }
        case .pointer:   // 포인터는 늘 바로 서 있고 짚는 곳만 따라간다.
            let to = spot.applying(t)
            m.start = CGPoint(x: start.x + to.x - spot.x, y: start.y + to.y - spot.y); m.end = CGPoint(x: end.x + to.x - spot.x, y: end.y + to.y - spot.y)
        case .image:
            m.place = rect.applying(t)
            m.part = part.applying(by.transform(CGSize(width: 1, height: 1)))
            m.turn = turn.then(by)
        default:
            m.start = start.applying(t); m.end = end.applying(t)
            m.points = points.map { $0.applying(t) }
            // 줄마다의 상자는 왼쪽 아래와 오른쪽 위 점으로 적는다.
            if !bands.isEmpty { m.points = bands.flatMap { let r = $0.applying(t); return [r.origin, CGPoint(x: r.maxX, y: r.maxY)] } }
            if by.mirrored { m.bend.y = -bend.y }
        }
        m.cropped = cropped
        return m
    }
    /// 넣은 이미지 하나만 제자리에서 돌린다.
    mutating func spin(_ by: Turn) {
        guard tool == .image else { return }
        let r = rect, s = by.size(r.size)
        part = part.applying(by.transform(CGSize(width: 1, height: 1)))
        turn = turn.then(by)
        place = CGRect(x: (r.midX - s.width / 2).rounded(), y: (r.midY - s.height / 2).rounded(), width: s.width, height: s.height)
    }
}

extension Drawing {
    /// 표시와 자른 곳까지 함께 돌린 그림.
    func turned(_ by: Turn, _ r: Renderer) -> Drawing {
        let t = by.transform(r.full(self).size)
        var d = self
        d.turn = turn.then(by)
        d.crop = crop?.applying(t); d.cut = cut?.applying(t)
        d.marks = marks.map { $0.turned(by, t) }
        d.tilt = by.mirrored ? -tilt : tilt
        return d.tucked(from: self, r)
    }
    /// 세워 둔 글이 이미지 밖으로 나가지 않게 안으로 들인다. 전에도 밖에 있던 것과 꼬리 끝은 그대로 둔다.
    func tucked(from old: Drawing, _ r: Renderer) -> Drawing {
        let view = r.contentRect(self), before = r.contentRect(old), marks = old.marks
        var d = self
        for i in d.marks.indices where [.text, .counter].contains(marks[i].tool) && !marks[i].erased && before.contains(marks[i].body) {
            let b = d.marks[i].body, was = d.marks[i].cropped
            let n = b.nudge(into: view)
            guard n != .zero else { continue }
            d.marks[i].start.x += n.x; d.marks[i].start.y += n.y
            if d.marks[i].tail != .zero { d.marks[i].tail.x -= n.x; d.marks[i].tail.y -= n.y }
            d.marks[i].cropped = was
        }
        return d
    }
}

extension Editor {
    /// 이미지를 통째로 돌리거나 뒤집는다. 자르는 중이면 틀도 따라간다.
    func turn(_ by: Turn) {
        let from = drawing.turn, frame = cropDraft
        checkpoint()
        drawing = drawing.turned(by, renderer)
        if let frame { followCrop(frame, from) }
        findText()
    }
    /// 고른 이미지만 돌리거나 뒤집는다.
    func turnSelected(_ by: Turn) {
        changeSelected { $0.spin(by) }
        findText()
    }
}

/// 돌리고 뒤집는 동안의 움직임. 앞뒤 화면을 겹쳐 함께 돌려서, 이미지는 한 장처럼 돌고 바로 선 글만 서서히 바뀐다.
struct Spin {
    let old: CGImage, new: CGImage, by: Turn
    /// 돌린 뒤의 배율이 전의 몇 배인지.
    let zoom: CGFloat
    var time: CGFloat = 0
    static let length: CGFloat = 0.34
    var done: Bool { time >= Self.length }

    func draw(in ctx: CGContext, _ bounds: CGRect, around c: CGPoint) {
        let u = 1 - min(1, time / Self.length), e = 1 - u * u * u
        func put(_ image: CGImage, _ step: CGFloat, _ k: CGFloat, _ alpha: CGFloat, back: Bool) {
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            if by.mirrored {   // 카드를 넘기듯 뒤집는다.
                let s = cos(.pi * e) * (back ? -1 : 1)
                ctx.scaleBy(x: by.quarters == 0 ? s : 1, y: by.quarters == 0 ? 1 : s)
            } else { ctx.rotate(by: [0, -0.5, -1, 0.5][by.quarters] * .pi * step) }
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: -c.x, y: -c.y)
            ctx.setAlpha(alpha)
            ctx.interpolationQuality = .low
            ctx.draw(image, in: bounds)
            ctx.restoreGState()
        }
        put(old, e, pow(zoom, e), 1, back: false)
        put(new, e - 1, pow(zoom, e - 1), e, back: true)
    }
}
