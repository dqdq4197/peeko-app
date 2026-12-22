import AppKit
import CoreText

enum Tool: String, CaseIterable, Codable {
    case select, arrow, line, pen, rect, ellipse, text, counter, highlight, pixelate, spotlight, crop

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .pen: "scribble.variable"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .counter: "1.circle.fill"
        case .highlight: "highlighter"
        case .pixelate: "mosaic.fill"
        case .spotlight: "flashlight.on.fill"
        case .crop: "crop"
        }
    }
    var title: String {
        switch self {
        case .select: "선택"
        case .arrow: "화살표"
        case .line: "선"
        case .pen: "펜"
        case .rect: "사각형"
        case .ellipse: "타원"
        case .text: "텍스트"
        case .counter: "번호"
        case .highlight: "형광펜"
        case .pixelate: "모자이크"
        case .spotlight: "스포트라이트"
        case .crop: "자르기"
        }
    }
    /// 한글 입력 상태에서도 듣도록 글자 대신 자판 위치로 받는 단축키.
    var key: (code: UInt16, name: String) {
        switch self {
        case .select: (9, "V")
        case .arrow: (0, "A")
        case .line: (37, "L")
        case .pen: (35, "P")
        case .rect: (15, "R")
        case .ellipse: (31, "O")
        case .text: (17, "T")
        case .counter: (45, "N")
        case .highlight: (4, "H")
        case .pixelate: (46, "M")
        case .spotlight: (1, "S")
        case .crop: (8, "C")
        }
    }
    var hasColor: Bool { ![.select, .pixelate, .spotlight, .crop].contains(self) }
    var hasWidth: Bool { hasColor && self != .highlight }
    var canFill: Bool { self == .rect || self == .ellipse }
}

struct Mark: Identifiable, Equatable {
    private(set) var id = UUID()
    var tool: Tool
    var start: CGPoint
    var end: CGPoint
    var color: CGColor
    var width: CGFloat
    var text = ""
    var number = 0
    var filled = false
    /// 펜으로 그린 점. 다른 도구에서는 비어 있다.
    var points: [CGPoint] = []

    var canFill: Bool { tool.canFill }
    var isLine: Bool { tool == .line || tool == .arrow }

    /// 맞춤에 쓰는 테두리. 선 굵기는 빼고 모양만 본다.
    var snapRect: CGRect { [.text, .counter, .pen].contains(tool) ? bounds : rect }

    /// 크기를 바꾸는 손잡이. 선은 양 끝, 상자 모양은 네 모서리.
    var handles: [CGPoint] {
        if isLine { return [start, end] }
        switch tool {
        case .rect, .ellipse, .highlight, .pixelate, .spotlight:
            let r = rect
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        default: return []
        }
    }
    /// i번째 손잡이를 끌 때 움직이지 않는 점.
    func anchor(for i: Int) -> CGPoint { isLine ? handles[1 - i] : handles[(i + 2) % 4] }

    func copy() -> Mark { var m = self; m.id = UUID(); return m }

    mutating func offset(_ dx: CGFloat, _ dy: CGFloat) {
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        start = moved(start); end = moved(end); points = points.map(moved)
    }
    /// 펜 자국을 매끄럽게 이은 곡선.
    var penPath: CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for i in points.indices.dropFirst().dropLast() {
            let a = points[i], b = points[i + 1]
            path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        path.addLine(to: points.last!)
        return path
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
    }
    var fontSize: CGFloat { width * 6 }
    var counterRadius: CGFloat { width * 4 }

    var line: CTLine {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)!
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
    }

    var bounds: CGRect {
        switch tool {
        case .text:
            return CTLineGetBoundsWithOptions(line, []).offsetBy(dx: start.x, dy: start.y)
        case .counter:
            return CGRect(x: start.x - counterRadius, y: start.y - counterRadius,
                          width: counterRadius * 2, height: counterRadius * 2)
        case .pen:
            return penPath.boundingBoxOfPath.insetBy(dx: -width / 2, dy: -width / 2)
        default: return rect.insetBy(dx: -width, dy: -width)
        }
    }

    func hit(_ p: CGPoint) -> Bool {
        func near(_ a: CGPoint, _ b: CGPoint, _ reach: CGFloat) -> Bool {
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy) < reach
        }
        if isLine { return near(start, end, width * 2 + 6) }
        if tool == .pen { return zip(points, points.dropFirst()).contains { near($0, $1, width + 6) } }
        return bounds.insetBy(dx: -6, dy: -6).contains(p)
    }
}

/// 이미지 픽셀 좌표(왼쪽 아래 원점)로 편집 내용을 보관한다. 화면 표시와 내보내기가 같은 draw를 쓴다.
struct Drawing: Equatable, Codable {
    var marks: [Mark] = []
    var crop: CGRect?
    /// backdrops의 번호 또는 solid. nil이면 배경 없음.
    var backdrop: Int?
    /// 단색 배경의 sRGB 값.
    var solidColor: [CGFloat] = [0.90, 0.92, 0.95, 1]
    /// 여백은 긴 변, 모서리는 짧은 변에 대한 비율.
    var padding: CGFloat = 0.07
    var corner: CGFloat = 0.02
    var shadow: CGFloat = 0.45

    static let solid = 100
    static func colors(_ i: Int, solid c: [CGFloat]) -> [CGColor] {
        if backdrops.indices.contains(i) { return backdrops[i].1 }
        let color = CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
        return [color, color]
    }
    static let backdrops: [(String, [CGColor])] = [
        ("바다", [CGColor(srgbRed: 0.16, green: 0.45, blue: 0.95, alpha: 1), CGColor(srgbRed: 0.35, green: 0.85, blue: 0.85, alpha: 1)]),
        ("노을", [CGColor(srgbRed: 0.98, green: 0.45, blue: 0.35, alpha: 1), CGColor(srgbRed: 0.98, green: 0.78, blue: 0.40, alpha: 1)]),
        ("숲", [CGColor(srgbRed: 0.08, green: 0.40, blue: 0.35, alpha: 1), CGColor(srgbRed: 0.60, green: 0.82, blue: 0.45, alpha: 1)]),
        ("먹", [CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1), CGColor(srgbRed: 0.32, green: 0.35, blue: 0.42, alpha: 1)]),
    ]
}

final class Renderer {
    let base: CGImage
    private let pixelated: CGImage
    var full: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }

    init(_ base: CGImage) {
        self.base = base
        // 원본 글자를 되살리기 어렵도록 큰 블록마다 평균을 낸 작은 이미지를 만들어 확대한다.
        let block = max(20, max(base.width, base.height) / 60)
        let small = CGSize(width: max(1, base.width / block), height: max(1, base.height / block))
        func redraw(_ image: CGImage, _ size: CGSize, _ quality: CGInterpolationQuality) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = quality
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
            return ctx.makeImage()
        }
        let full = CGSize(width: base.width, height: base.height)
        // 실패하면 원본이 비치지 않도록 1픽셀 단색으로 대신한다.
        pixelated = redraw(base, small, .high).flatMap { redraw($0, full, .none) }
            ?? redraw(base, CGSize(width: 1, height: 1), .high)!
    }

    func contentRect(_ d: Drawing) -> CGRect { d.crop?.intersection(full) ?? full }

    func outputRect(_ d: Drawing) -> CGRect {
        let content = contentRect(d)
        guard d.backdrop != nil else { return content }
        let pad = (max(content.width, content.height) * d.padding).rounded()
        return content.insetBy(dx: -pad, dy: -pad)
    }

    /// ctx의 원점과 배율은 이미지 좌표에 맞춰져 있어야 한다.
    func draw(_ d: Drawing, in ctx: CGContext) {
        let content = contentRect(d)
        ctx.saveGState()
        if let i = d.backdrop {
            let out = outputRect(d)
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                      colors: Drawing.colors(i, solid: d.solidColor) as CFArray, locations: [0, 1])!
            ctx.saveGState()
            ctx.clip(to: out)
            ctx.drawLinearGradient(gradient, start: CGPoint(x: out.minX, y: out.maxY),
                                   end: CGPoint(x: out.maxX, y: out.minY), options: [])
            ctx.restoreGState()
            let side = min(content.width, content.height), radius = side * d.corner
            let path = CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.saveGState()
            // 그림자는 변환을 따르지 않으므로 배율을 직접 곱하고, 뒤집힌 뷰에서도 같도록 방향을 두지 않는다.
            let zoom = hypot(ctx.ctm.a, ctx.ctm.b)
            ctx.setShadow(offset: .zero, blur: side * 0.06 * zoom,
                          color: CGColor(gray: 0, alpha: d.shadow))
            ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(path); ctx.clip()
        } else {
            ctx.clip(to: content)
        }
        ctx.draw(base, in: full)
        // 모자이크는 항상 가장 아래에 깔아 다른 표시를 가리지 않는다.
        for m in d.marks where m.tool == .pixelate {
            ctx.saveGState(); ctx.clip(to: m.rect); ctx.draw(pixelated, in: full); ctx.restoreGState()
        }
        let spots = d.marks.filter { $0.tool == .spotlight }
        if !spots.isEmpty {
            // 겹친 영역도 밝게 유지되도록 투명 레이어에서 구멍을 낸다.
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.6)); ctx.fill(full)
            ctx.setBlendMode(.clear)
            spots.forEach { ctx.fill($0.rect) }
            ctx.endTransparencyLayer()
        }
        for m in d.marks { draw(m, in: ctx) }
        ctx.restoreGState()
    }

    private func draw(_ m: Mark, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(m.color); ctx.setFillColor(m.color)
        ctx.setLineWidth(m.width); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        switch m.tool {
        case .line:
            ctx.move(to: m.start); ctx.addLine(to: m.end); ctx.strokePath()
        case .arrow:
            let angle = atan2(m.end.y - m.start.y, m.end.x - m.start.x)
            let length = hypot(m.end.x - m.start.x, m.end.y - m.start.y)
            guard length > 1 else { return }
            let head = min(m.width * 4.5, length)
            let neck = CGPoint(x: m.end.x - cos(angle) * head * 0.8, y: m.end.y - sin(angle) * head * 0.8)
            ctx.move(to: m.start); ctx.addLine(to: neck); ctx.strokePath()
            ctx.move(to: m.end)
            for side in [0.45, -0.45] {
                ctx.addLine(to: CGPoint(x: m.end.x - cos(angle + side) * head, y: m.end.y - sin(angle + side) * head))
            }
            ctx.closePath(); ctx.fillPath()
        case .pen:
            ctx.addPath(m.penPath); ctx.strokePath()
        case .rect:
            if m.filled { ctx.fill(m.rect) } else { ctx.stroke(m.rect) }
        case .ellipse:
            if m.filled { ctx.fillEllipse(in: m.rect) } else { ctx.strokeEllipse(in: m.rect) }
        case .highlight:
            ctx.setBlendMode(.multiply); ctx.setAlpha(0.45); ctx.fill(m.rect)
        case .text:
            ctx.textMatrix = .identity
            ctx.textPosition = m.start
            CTLineDraw(m.line, ctx)
        case .counter:
            ctx.fillEllipse(in: m.bounds)
            var label = m
            label.text = "\(m.number)"
            label.color = CGColor(gray: 1, alpha: 1)
            label.width = m.width * 0.8
            let line = label.line, b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: m.start.x - b.midX, y: m.start.y - b.midY)
            CTLineDraw(line, ctx)
        case .select, .pixelate, .spotlight, .crop: break
        }
    }

    func export(_ d: Drawing) -> CGImage? {
        let out = outputRect(d).integral
        guard out.width >= 1, out.height >= 1,
              let ctx = CGContext(data: nil, width: Int(out.width), height: Int(out.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: -out.minX, y: -out.minY)
        draw(d, in: ctx)
        return ctx.makeImage()
    }
}
