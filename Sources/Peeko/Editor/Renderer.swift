import AppKit
import CoreText

final class Renderer {
    let base: CGImage
    /// 덩어리마다 평균 낸 작은 이미지. 세기별로 한 번만 만든다.
    private var averaged: [String: CGImage] = [:]
    var edges: [String: Edge] = [:], blurred: [String: CGImage] = [:]
    var thumbs: [String: CGImage] = [:]
    var tones: [TonedImage] = [], copies: [TonedImage] = [], tint: (tone: Tone, colors: [CGColor])?
    /// 보정을 바꾸는 중인지. 켜져 있으면 화면 크기의 사본에 색을 입힌다.
    var tuning = false
    /// 기울기가 바뀌는 중인지. 이때도 화면 크기의 사본을 돌린다.
    var leaning = false
    /// 지금 그리는 화면의 색. 그리는 면이 알려 주지 않을 때 쓴다.
    var screenSpace: CGColorSpace?
    /// 여러 코어가 나눠 그린 횟수.
    var shared = 0
    private(set) lazy var autoColors = Self.dominant(base)
    /// 합친 이미지의 빈 곳에 칠할 색. 원본 둘레에서 가장 흔한 색이다.
    private(set) lazy var gapColor: CGColor = { let e = edge(full, Drawing()); return e.transparent ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) : e.color }()
    var full: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }

    init(_ base: CGImage) { self.base = base }

    /// 이미지를 끄는 동안에는 종이가 매번 달라진다. 배경색이나 흐림처럼 작게 줄여 보는 것은 미리 줄여 둔 이미지로 빠르게 셈하고, 놓으면 제대로 다시 한다.
    var live = false
    /// 저장본을 만드는 동안에는 돋보기를 줄이지 않고 셈한다.
    private(set) var exporting = false
    var lenses: [UUID: LensCache] = [:]
    /// 빠르게 셈한 결과가 저장본에 섞이지 않게 이름을 나눈다.
    var liveKey: String { live ? "live " : "" }
    private var minis: [ObjectIdentifier: CGImage] = [:]
    static let miniSide = 600
    /// 돌린 원본. 되돌리기를 오갈 때 다시 만들지 않게 최근 둘만 둔다.
    private var turns: [(turn: Turn, image: CGImage)] = []
    func turned(_ t: Turn) -> CGImage {
        if let made = turns.first(where: { $0.turn == t }) { return made.image }
        let made = t.apply(base)
        turns.append((t, made))
        if turns.count > 2 {   // 버린 이미지에 딸린 사본이 다른 이미지의 것으로 잘못 쓰이지 않게 함께 버린다.
            let id = ObjectIdentifier(turns.removeFirst().image)
            minis[id] = nil; screens[id] = nil; making[id] = nil
        }
        return made
    }
    func mini(_ image: CGImage) -> CGImage {
        if max(image.width, image.height) <= Self.miniSide { return image }
        if let made = minis[ObjectIdentifier(image)] { return made }
        let made = Self.shrunk(image, to: CGFloat(Self.miniSide)) ?? image
        minis[ObjectIdentifier(image)] = made
        return made
    }
    /// 화면에 보이는 크기와 화면의 색으로 줄여 둔 사본. 끄는 동안에만 쓰고, 멈추면 원본으로 또렷하게 그린다.
    private var screens: [ObjectIdentifier: CGImage] = [:], making: [ObjectIdentifier: Int] = [:]
    /// scale은 이미지 좌표 하나가 차지하는 화면 화소. 뒤에서 만들고, 다 되기 전에는 원본을 쓴다.
    func prepareScreen(_ d: Drawing, scale: CGFloat, space: CGColorSpace?) {
        let inserts = d.marks.filter { $0.tool == .image && $0.insert != nil && $0.part.width > 0 }
        guard !live, !inserts.isEmpty else { return }
        var wanted: [(CGImage, CGFloat)] = [(base(d), full(d).width * scale)]
        for m in inserts { wanted.append((m.picture!, m.rect.width / m.part.width * scale)) }
        let ids = Set(wanted.map { ObjectIdentifier($0.0) })
        screens = screens.filter { ids.contains($0.key) }; making = making.filter { ids.contains($0.key) }
        let space = space.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        for (image, width) in wanted {
            let id = ObjectIdentifier(image), w = Int(width.rounded(.up)), h = Int((width * CGFloat(image.height) / CGFloat(image.width)).rounded(.up))
            // 원본과 크기가 비슷하면 사본을 둘 까닭이 없다.
            guard w > 0, h > 0, width < CGFloat(image.width) * 0.8 else { screens[id] = nil; making[id] = nil; continue }
            guard making[id] != w else { continue }
            making[id] = w
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                c?.interpolationQuality = .high
                c?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                let made = c?.makeImage()
                DispatchQueue.main.async { if let self, self.making[id] == w { self.screens[id] = made } }
            }
        }
    }
    /// 끄는 동안 화면에 그릴 이미지. 키우는 중이라 사본이 많이 모자라면 원본을 쓴다.
    func shown(_ image: CGImage, width: CGFloat, in ctx: CGContext) -> CGImage {
        guard live, let s = screens[ObjectIdentifier(image)] else { return image }
        return CGFloat(s.width) >= width * hypot(ctx.ctm.a, ctx.ctm.b) * 0.75 ? s : image
    }
    var screenCount: Int { screens.count }

    /// 처음 끌 때 멈칫하지 않게, 필요한 것을 미리 만들어 둔다.
    func warm(_ d: Drawing) {
        let inserts = d.marks.compactMap(\.picture)
        guard !inserts.isEmpty else { return }
        for i in [base(d)] + inserts { _ = mini(i) }
        _ = gapColor
    }

    /// 원본 글자를 되살리기 어렵도록 덩어리마다 평균만 남긴다. 가장 약하게 해도 글자가 읽히지 않는 크기에서 시작한다.
    private func rawAverage(_ strength: CGFloat, _ d: Drawing) -> CGImage {
        let level = Int((min(1, max(0, strength)) * 8).rounded()), key = "\(liveKey)\(level) \(paperKey(d))"
        if let made = averaged[key] { return made }
        let whole = paper(d), block = max(20, (max(whole.width, whole.height) / 60).rounded(.down)) * (1 + CGFloat(level) * 0.375)
        // 실패하면 원본이 비치지 않도록 1픽셀 단색으로 대신한다.
        let made = paperImage(d, whole, max(1, Int(whole.width / block)), max(1, Int(whole.height / block))) ?? paperImage(d, whole, 1, 1)!
        if averaged.count > 16 { averaged = [:] }
        averaged[key] = made
        return made
    }

    func contentRect(_ d: Drawing) -> CGRect {
        let whole = paper(d)
        guard let c = d.crop?.intersection(whole), !c.isNull, c.width >= 1, c.height >= 1 else { return whole }
        return c
    }

    func outputRect(_ d: Drawing) -> CGRect { layout(d).out }

    /// ctx의 원점과 배율은 이미지 좌표에 맞춰져 있어야 한다. 움직이는 동안에는 자리(at)와 사라지는 배경(from)을 따로 준다.
    func draw(_ d: Drawing, in ctx: CGContext, at place: Layout? = nil, from old: (stage: Stage, left: CGFloat)? = nil, depth: Int = 0) {
        let content = contentRect(d), l = place ?? layout(d), out = l.out, card = l.cardPath
        ctx.saveGState()
        ctx.clip(to: out)
        if let old, old.left > 0 {
            // 배경끼리는 겹쳐서 바뀌고, 없던 배경은 서서히 나타난다.
            if d.backdrop == nil { ctx.saveGState(); ctx.setAlpha(old.left); fill(old.stage, of: d, in: out, ctx); ctx.restoreGState() } else {
                fill(old.stage, of: d, in: out, ctx)
                ctx.saveGState(); ctx.setAlpha(1 - old.left); fill(d.stage, of: d, in: out, ctx); ctx.restoreGState()
            }
        } else { fill(d.stage, of: d, in: out, ctx) }
        let edge = d.backdrop == nil ? nil : edge(content, d)
        if d.backdrop != nil || l.shadow > 0 {
            ctx.saveGState()
            // 그림자는 변환을 따르지 않으므로 배율을 직접 곱하고, 뒤집힌 뷰에서도 같도록 방향을 두지 않는다.
            ctx.setShadow(offset: .zero, blur: min(l.card.width, l.card.height) * Layout.shadowSize * hypot(ctx.ctm.a, ctx.ctm.b), color: CGColor(gray: 0, alpha: l.shadow))
            if edge?.transparent == true {   // 창 캡처는 자기 모양대로 그림자를 낸다.
                ctx.beginTransparencyLayer(auxiliaryInfo: nil); ctx.clip(to: content); paintPaper(d, in: ctx); ctx.endTransparencyLayer()
            } else { ctx.addPath(card); ctx.setFillColor(edge?.color ?? CGColor(gray: 0, alpha: 1)); ctx.fillPath() }
            ctx.restoreGState()
        }
        ctx.saveGState()
        if edge?.transparent != true { ctx.addPath(card); ctx.clip() }
        ctx.saveGState()
        ctx.clip(to: content)
        paintPaper(d, in: ctx)
        // 고쳐 쓴 글자의 원래 자리를 먼저 덮는다.
        for m in d.marks { if let p = m.patch { paintPatch(p, d.tone, in: ctx) } }
        // 모자이크는 항상 가장 아래에 깔아 다른 표시를 가리지 않는다.
        for m in d.marks where m.tool == .pixelate {
            ctx.saveGState()
            ctx.clip(to: m.rect)
            if m.style == 2 { ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(m.rect) } else {
                // 흐림은 평균 낸 색 사이를 부드럽게 잇는다. 원본을 흐리는 것이 아니라서 되돌릴 정보가 남지 않는다.
                ctx.interpolationQuality = m.style == 1 ? .high : .none
                ctx.draw(toned(rawAverage(m.strength, d.untoned), d.tone.flat), in: paper(d))
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
        let spots = d.marks.filter { $0.tool == .spotlight && !$0.isLens }
        if !spots.isEmpty {
            // 겹친 영역도 밝게 유지되도록 투명 레이어에서 구멍을 낸다.
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(CGColor(gray: 0, alpha: d.dim)); ctx.fill(l.card.union(content))
            ctx.setBlendMode(.clear)
            for m in spots {
                let c = min(CGFloat(max(base.width, base.height)) / 250, m.rect.width / 2, m.rect.height / 2)
                if m.style == 1 { ctx.fillEllipse(in: m.rect) } else { ctx.addPath(CGPath(roundedRect: m.rect, cornerWidth: c, cornerHeight: c, transform: nil)); ctx.fillPath() }
            }
            ctx.endTransparencyLayer()
        }
        ctx.restoreGState()
        // 표시는 여백과 배경까지 나가도 맨 위에 보인다.
        for (i, m) in d.marks.enumerated() {
            func paint() { if m.isLens { drawLens(i, of: d, in: ctx, at: l, from: old, depth: depth) } else { Self.paint(m.inked(d.tone), in: ctx) } }
            guard m.cropped else { paint(); continue }
            ctx.saveGState()
            if edge?.transparent != true { ctx.addPath(card); ctx.clip() }
            ctx.clip(to: content)
            paint()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// 표시 하나를 그린다. 옵션 막대의 미리보기도 이것을 쓴다.
    /// 저장되지 않는 바깥쪽을 옅게 보여, 끌고 나간 표시를 놓치지 않게 한다. 편집 화면에서만 쓴다.
    static func paintOutside(_ marks: [Mark], of out: CGRect, in ctx: CGContext) {
        let gone = marks.filter { !$0.cropped && !out.contains($0.bounds) }
        guard !gone.isEmpty else { return }
        ctx.saveGState()
        ctx.addRect(gone.reduce(out) { $0.union($1.bounds.insetBy(dx: -$1.width * 6, dy: -$1.width * 6)) }); ctx.addRect(out)
        ctx.clip(using: .evenOdd)
        ctx.setAlpha(0.35)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for m in gone { paint(m, in: ctx) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    static func paint(_ m: Mark, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(m.color); ctx.setFillColor(m.color)
        ctx.setLineWidth(m.width); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        if m.shadow, m.canShadow {
            // 그림자는 변환을 따르지 않으므로 배율을 직접 곱하고, 화면과 저장본이 같도록 방향을 두지 않는다. 겹친 부분이 따로 그림자를 만들지 않게 한 장으로 묶는다.
            let k = hypot(ctx.ctm.a, ctx.ctm.b)
            ctx.setShadow(offset: .zero, blur: m.width * 1.4 * k, color: CGColor(gray: 0, alpha: 0.5))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if m.shadow, m.canShadow { ctx.endTransparencyLayer() } }
        switch m.tool {
        case .line: ctx.addPath(m.strokes()); ctx.strokePath()
        case .arrow: arrow(m, in: ctx)
        case .pen where m.isBrush: ctx.addPath(m.brushPath); ctx.fillPath()
        case .pen:
            // 마커는 형광펜과 달리 어두운 화면 위에서도 보인다.
            if m.isMarker { ctx.setAlpha(0.42); ctx.setLineWidth(m.strokeWidth); ctx.setLineCap(.butt) }
            ctx.addPath(m.penPath); ctx.strokePath()
        case .rect, .ellipse:
            if m.filled { ctx.addPath(m.outline); ctx.fillPath(); break }
            if m.sheer { ctx.saveGState(); ctx.setAlpha(0.22); ctx.addPath(m.outline); ctx.fillPath(); ctx.restoreGState() }
            ctx.addPath(!m.isDashed ? m.outline : m.tool == .ellipse ? Dash.ellipse(m.rect, width: m.width) : m.corner > 0 ? Dash.round(m.rect, corner: m.corner, width: m.width) : Dash.rect(m.rect, width: m.width))
            ctx.strokePath()
        case .highlight:
            ctx.setBlendMode(.multiply); ctx.setAlpha(0.45)
            if m.isStroke { ctx.setLineWidth(m.strokeWidth); ctx.addPath(m.penPath); ctx.strokePath() } else if m.bands.isEmpty { ctx.fill(m.rect) } else {
                let path = CGMutablePath()
                for b in m.bands where b.width > 0 && b.height > 0 { let c = min(b.height * 0.16, b.width / 2); path.addRoundedRect(in: b, cornerWidth: c, cornerHeight: c) }
                ctx.addPath(path); ctx.fillPath()
            }
        case .text: text(m, in: ctx)
        case .counter: counter(m, in: ctx)
        case .pointer:
            if let i = m.insert { ctx.interpolationQuality = .high; ctx.draw(i.image, in: m.rect) }
        case .select, .pixelate, .spotlight, .crop, .image: break
        }
    }

    private static func arrow(_ m: Mark, in ctx: CGContext) {
        let length = hypot(m.end.x - m.start.x, m.end.y - m.start.y)
        guard length > 1 else { return }
        if m.style == 3 {   // 꼬리에서 촉으로 갈수록 두꺼워지는 한 덩어리
            let ux = (m.end.x - m.start.x) / length, uy = (m.end.y - m.start.y) / length, w = m.width
            let head = min(w * 6, length * 0.6), neck = length - head * 0.78
            func at(_ along: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: m.start.x + ux * along - uy * side, y: m.start.y + uy * along + ux * side) }
            let half = min(w * 1.15, head * 0.3)
            ctx.move(to: at(0, w * 0.1)); ctx.addLine(to: at(neck, half)); ctx.addLine(to: at(length - head, head * 0.46)); ctx.addLine(to: at(length, 0))
            ctx.addLine(to: at(length - head, -head * 0.46)); ctx.addLine(to: at(neck, -half)); ctx.addLine(to: at(0, -w * 0.1)); ctx.closePath()
            ctx.setLineWidth(w * 0.45)
            ctx.drawPath(using: .fillStroke)
            return
        }
        let head = min(m.width * 4.5, m.style == 2 ? length * 0.45 : length)
        /// 끝점에서 촉 길이만큼 떨어진 곳. 곡선이면 촉이 선을 따라 기울게 그 점을 바라본다.
        func neck(_ tip: CGFloat) -> CGFloat {
            var near: CGFloat = tip, far: CGFloat = m.style == 2 ? 0.5 : 1 - tip
            let p = m.along(tip)
            for _ in 0..<20 { let t = (near + far) / 2, q = m.along(t); if hypot(q.x - p.x, q.y - p.y) < head * 0.8 { near = t } else { far = t } }
            return (near + far) / 2
        }
        func tip(_ t: CGFloat, _ n: CGFloat) {
            let p = m.along(t), q = m.along(n), angle = atan2(p.y - q.y, p.x - q.x)
            ctx.move(to: p)
            for side in [0.45, -0.45] { ctx.addLine(to: CGPoint(x: p.x - cos(angle + side) * head, y: p.y - sin(angle + side) * head)) }
            ctx.closePath(); ctx.fillPath()
        }
        let last = neck(1), first = m.style == 2 ? neck(0) : 0
        ctx.addPath(m.strokes(first, last)); ctx.strokePath()
        tip(1, last)
        if m.style == 2 { tip(0, first) }
    }

    static func text(_ m: Mark, in ctx: CGContext) {
        if m.erased { return }
        if m.style == 5 { keys(m, in: ctx); return }
        let ink = m.ink, lines = m.lines
        if m.isBox {
            let path = m.boxPath
            if m.rim {
                ctx.saveGState()
                if m.style == 4 { ctx.addRect(path.boundingBoxOfPath.insetBy(dx: -m.rimWidth * 3, dy: -m.rimWidth * 3)); ctx.addPath(path); ctx.clip(using: .evenOdd) }   // 비치는 안쪽에 테두리가 비쳐 보이지 않게
                ctx.setStrokeColor(m.rimColor); ctx.setLineWidth(m.rimWidth * 2 + (m.style == 4 ? m.fontSize * 0.075 : 0))
                ctx.addPath(path); ctx.strokePath()
                ctx.restoreGState()
            }
            if m.style == 4 {   // 글이 읽히게 바탕을 고르게 한 뒤 색을 옅게 얹는다.
                ctx.setFillColor(Mark.contrast(m.color).copy(alpha: 0.78)!); ctx.addPath(path); ctx.fillPath()
                ctx.setFillColor(m.color.copy(alpha: 0.16)!); ctx.addPath(path); ctx.fillPath()
                ctx.setStrokeColor(m.color); ctx.setLineWidth(m.fontSize * 0.075); ctx.addPath(path); ctx.strokePath()
            } else { ctx.addPath(path); ctx.fillPath() }
        }
        if m.style == 3 {   // 줄마다 글이 있는 만큼만 칠한다.
            let v = m.color.components ?? [1, 0.84, 0.1], pale = (0..<3).map { (v.count >= 3 ? v[$0] : v[0]) * 0.5 + 0.5 }
            ctx.setFillColor(CGColor(srgbRed: pale[0], green: pale[1], blue: pale[2], alpha: 1))
            let path = CGMutablePath(), h = m.lineHeight, f = m.face
            for l in lines {
                let w = CGFloat(CTLineGetTypographicBounds(l.line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(l.line)), mid = l.at.y + (f.ascender + f.descender) / 2
                if w > 0 { path.addRoundedRect(in: CGRect(x: l.at.x - m.fontSize * 0.18, y: mid - h / 2 - 0.5, width: w + m.fontSize * 0.36, height: h + 1), cornerWidth: m.fontSize * 0.1, cornerHeight: m.fontSize * 0.1) }
            }
            ctx.addPath(path); ctx.fillPath()
        }
        if m.bare { return }
        ctx.textMatrix = .identity
        func outline(_ color: CGColor, _ width: CGFloat) {
            for l in lines { ctx.addPath(glyphs(l.line, at: l.at)) }
            ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
        }
        if m.style == 1 { outline(Mark.contrast(m.color), m.fontSize * (m.font == 1 ? 0.25 : 0.2)) }
        if m.plump > 0 { outline(ink, m.fontSize * m.plump) }
        ctx.setFillColor(ink)
        for l in lines { ctx.textPosition = l.at; CTLineDraw(l.line, ctx) }
    }
    /// 녹화 화면의 글에 쓰는 것과 같은 밝은 자판.
    private static func keys(_ m: Mark, in ctx: CGContext) {
        ctx.textMatrix = .identity
        func line(_ s: String, _ f: NSFont) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, Mark.inkFromContext: true])) }
        for k in m.keys {
            guard k.cap else {
                ctx.setFillColor(m.color); ctx.textPosition = CGPoint(x: k.box.minX, y: k.box.midY - m.face.capHeight / 2); CTLineDraw(line(k.text, m.face), ctx); continue
            }
            let bend = m.fontSize * 0.3, lip = m.fontSize * 0.1, top = CGRect(x: k.box.minX, y: k.box.minY + lip, width: k.box.width, height: k.box.height - lip)
            ctx.setFillColor(CGColor(gray: 0.66, alpha: 1)); ctx.addPath(CGPath(roundedRect: k.box, cornerWidth: bend, cornerHeight: bend, transform: nil)); ctx.fillPath()
            ctx.setFillColor(CGColor(gray: 0.975, alpha: 1)); ctx.addPath(CGPath(roundedRect: top, cornerWidth: bend, cornerHeight: bend, transform: nil)); ctx.fillPath()
            ctx.setStrokeColor(CGColor(gray: 0.72, alpha: 1)); ctx.setLineWidth(m.fontSize * 0.035); ctx.addPath(CGPath(roundedRect: top, cornerWidth: bend, cornerHeight: bend, transform: nil)); ctx.strokePath()
            let f = Mark.capFont(m.fontSize), l = line(k.text, f), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
            ctx.setFillColor(CGColor(gray: 0.13, alpha: 1)); ctx.textPosition = CGPoint(x: top.midX - b.midX, y: k.text.allSatisfy(\.isASCII) ? top.midY - f.capHeight / 2 : top.midY - b.midY); CTLineDraw(l, ctx)
        }
    }
    private static func glyphs(_ line: CTLine, at p: CGPoint) -> CGPath {
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyph = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyph); CTRunGetPositions(run, CFRange(), &at)
            for i in 0..<n { if let g = CTFontCreatePathForGlyph(font, glyph[i], nil) { path.addPath(g, transform: CGAffineTransform(translationX: p.x + at[i].x, y: p.y + at[i].y)) } }
        }
        return path
    }

    private static func counter(_ m: Mark, in ctx: CGContext) {
        let edge = m.width * 0.8
        if m.rim {   // 바깥으로만 보이게 먼저 두껍게 칠하고 그 위에 번호를 그린다.
            ctx.saveGState()
            ctx.setStrokeColor(m.rimColor); ctx.setFillColor(m.rimColor)
            let path = m.counterPath(inset: m.style == 1 ? edge / 2 : 0)
            ctx.setLineWidth(m.rimWidth * 2 + (m.style == 1 ? edge : 0)); ctx.addPath(path); ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
        }
        var ink = Mark.contrast(m.color)
        switch m.style {
        case 1:   // 안쪽은 읽기 쉬운 바탕색으로 채운다
            let path = m.counterPath(inset: edge / 2)
            ctx.setFillColor(ink); ctx.addPath(path); ctx.fillPath()
            ctx.setLineWidth(edge); ctx.addPath(path); ctx.strokePath()
            ink = m.color
        default: ctx.addPath(m.counterPath()); ctx.fillPath()
        }
        let number = "\(m.number)", size = m.width * (number.count > 2 ? 3.4 : 4.8) * (m.style == 1 ? 0.92 : 1)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: number, attributes: [.font: Mark.font(0, size), Mark.inkFromContext: true]))
        let g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textMatrix = .identity
        ctx.setFillColor(ink)
        ctx.textPosition = CGPoint(x: m.start.x - g.midX, y: m.start.y - g.midY)
        CTLineDraw(line, ctx)
    }

    func export(_ d: Drawing) -> CGImage? {
        let was = live
        live = false; exporting = true
        defer { live = was; exporting = false }
        let out = outputRect(d).integral
        guard out.width >= 1, out.height >= 1,
              let ctx = CGContext(data: nil, width: Int(out.width), height: Int(out.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: -out.minX, y: -out.minY)
        draw(d, in: ctx)
        return ctx.makeImage()
    }
}
