import AppKit

/// 커서 주변 화소를 확대하고 좌표와 색을 보여 준다.
final class LoupeLayer: CALayer {
    private(set) var color = ""
    private let image: CGImage, picture = CALayer(), mark = CALayer(), badge = BadgeLayer()
    private let count = 11, cell: CGFloat = 8
    private var half: Int { count / 2 }
    private let ctx: CGContext

    init(image: CGImage) {
        self.image = image
        ctx = CGContext(data: nil, width: 11, height: 11, bitsPerComponent: 8, bytesPerRow: 44, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        super.init()
        let side = CGFloat(count) * cell
        bounds.size = CGSize(width: side, height: side + 32)
        picture.frame = CGRect(x: 0, y: 32, width: side, height: side)
        picture.magnificationFilter = .nearest
        picture.cornerRadius = 12
        picture.masksToBounds = true
        picture.borderWidth = 1.5
        picture.borderColor = CGColor(gray: 1, alpha: 0.95)
        mark.frame = CGRect(x: CGFloat(half) * cell - 1, y: 32 + CGFloat(half) * cell - 1, width: cell + 2, height: cell + 2)
        mark.borderWidth = 1.5
        mark.borderColor = CGColor(srgbRed: 1, green: 0.25, blue: 0.4, alpha: 1)
        shadowOpacity = 0.35; shadowRadius = 6; shadowOffset = .zero
        [picture, mark, badge].forEach(addSublayer)
    }
    override init(layer: Any) { let l = layer as! LoupeLayer; image = l.image; ctx = l.ctx; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func look(at c: CGPoint, in area: CGRect) {
        let px = min(image.width - 1, max(0, Int(c.x * CGFloat(image.width) / area.width)))
        let py = min(image.height - 1, max(0, Int((area.height - c.y) * CGFloat(image.height) / area.height)))
        let want = CGRect(x: px - half, y: py - half, width: count, height: count)
        let piece = want.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: count, height: count))
        ctx.interpolationQuality = .none
        if let part = image.cropping(to: piece) {
            ctx.draw(part, in: CGRect(x: piece.minX - want.minX, y: want.maxY - piece.maxY, width: piece.width, height: piece.height))
        }
        picture.contents = ctx.makeImage()
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self) + half * count * 4 + half * 4
        badge.contentsScale = contentsScale
        color = String(format: "#%02X%02X%02X", p[0], p[1], p[2])
        badge.set("\(Int(c.x)), \(Int(area.height - c.y))  \(color)")
        badge.position = CGPoint(x: bounds.midX, y: 14)
        // 십자 끝에 거의 붙인다. 이름표가 그림보다 넓어서 화면 끝에서는 이름표 너비로 따진다.
        let near: CGFloat = 16, extra = max(0, (badge.bounds.width - bounds.width) / 2)
        var o = CGPoint(x: c.x + near, y: c.y - near - bounds.height)
        if o.x + bounds.width + extra > area.width - 8 { o.x = c.x - near - bounds.width }
        if o.y < 8 { o.y = c.y + near }
        o.x = max(o.x, extra + 4)
        frame = CGRect(origin: o, size: bounds.size)
    }
}
