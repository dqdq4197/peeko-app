import AppKit
import CoreText

enum Tool: String, CaseIterable, Codable {
    case select, arrow, line, pen, rect, ellipse, text, counter, highlight, pixelate, spotlight, crop, image

    /// 없으면 ToolIcon이 직접 그린다.
    var symbol: String? {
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
        case .spotlight: nil
        case .crop: "crop"
        case .image: "photo.badge.plus"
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
        case .image: "이미지 넣기"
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
        case .image: (34, "I")
        }
    }
    /// 옵션 막대에 나오는 순서대로의 모양. symbol이 없으면 실제 표시를 작게 그려 보여 준다.
    var variants: [(value: Int, name: String, symbol: String?)] {
        switch self {
        case .arrow: [(0, "직선", nil), (1, "곡선", nil), (2, "양쪽 화살표", nil), (3, "날렵하게", nil)]
        case .text: [(0, "글자만", nil), (1, "외곽선", nil), (2, "상자", nil)]
        case .counter: [(0, "원", nil), (1, "테두리", nil), (2, "사각형", nil)]
        case .highlight: [(2, "글자 줄에 맞추기", "character.cursor.ibeam"), (1, "자유롭게 긋기", "scribble.variable"), (0, "상자", "rectangle.fill")]
        case .pixelate: [(0, "모자이크", "mosaic.fill"), (1, "흐림", "drop.fill"), (2, "검게 칠하기", "rectangle.fill")]
        case .spotlight: [(0, "사각형", "rectangle"), (1, "타원", "circle"), (Lens.style, "돋보기", "plus.magnifyingglass")]
        default: []
        }
    }
    var hasShadow: Bool { [.arrow, .line, .pen, .rect, .ellipse, .text, .counter].contains(self) }
    var hasColor: Bool { ![.select, .pixelate, .spotlight, .crop, .image].contains(self) }
    var hasWidth: Bool { hasColor && self != .highlight }
    var canFill: Bool { self == .rect || self == .ellipse }
}

struct Mark: Identifiable, Equatable {
    private(set) var id = UUID()
    var tool: Tool
    var start: CGPoint { didSet { if start != oldValue { cropped = false } } }
    var end: CGPoint { didSet { if end != oldValue { cropped = false } } }
    var color: CGColor
    var width: CGFloat
    var text = ""
    var number = 0
    var filled = false
    /// 펜과 자유 형광펜은 지나간 점, 글자 줄 형광펜은 줄마다 왼쪽 아래와 오른쪽 위 점.
    var points: [CGPoint] = []
    /// 도구마다의 모양. Tool.variants의 값.
    var style = 0
    /// 글꼴: 0 기본, 1 둥근, 2 고정폭.
    var font = 0
    var shadow = false
    /// 모자이크와 흐림의 세기(0~1).
    var strength: CGFloat = 0
    /// 곡선 화살표가 가운데에서 휜 정도. 길이에 대한 비율이라 끝을 옮겨도 휜 모양이 유지된다.
    var bend = CGPoint.zero
    /// 번호의 가운데나 글의 시작점에서 꼬리 끝까지. 0이면 꼬리가 없다.
    var tail = CGPoint.zero { didSet { if tail != oldValue { cropped = false } } }
    /// 어떤 바탕에서도 또렷하게 번호와 글 상자 바깥에 흰 테두리를 두른다.
    var rim = false
    /// 글이 접히는 폭. 0이면 접지 않는다.
    var wrap: CGFloat = 0
    /// 넣은 이미지와 그중 보이는 부분(0~1, 왼쪽 아래 원점).
    var insert: Insert? { didSet { insertID = insert?.id } }
    var insertID: String?
    var part = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// 자르기로 잘려 나간 표시. 이미지 안에서만 보이고, 옮기면 풀려 여백과 배경 위에도 보인다.
    var cropped = false
    /// 돋보기의 배율.
    var zoom: CGFloat = 2

    var canFill: Bool { tool.canFill }
    var isLine: Bool { tool == .line || tool == .arrow }
    var isCurved: Bool { tool == .arrow && style == 1 }
    /// 손으로 그은 선인지.
    var isStroke: Bool { tool == .pen || tool == .highlight && style == 1 }
    var strokeWidth: CGFloat { tool == .highlight ? width * 5 : width }
    /// 글자 줄 형광펜의 줄마다의 상자.
    var bands: [CGRect] {
        guard tool == .highlight, style == 2 else { return [] }
        return stride(from: 0, to: points.count - 1, by: 2).map { CGRect(x: points[$0].x, y: points[$0].y, width: points[$0 + 1].x - points[$0].x, height: points[$0 + 1].y - points[$0].y) }
    }
    static let defaultBend = CGPoint(x: 0, y: 0.18)
    /// 곡선의 한가운데 점.
    var middle: CGPoint {
        let dx = end.x - start.x, dy = end.y - start.y
        return CGPoint(x: (start.x + end.x) / 2 + dx * bend.x - dy * bend.y, y: (start.y + end.y) / 2 + dy * bend.x + dx * bend.y)
    }
    mutating func bendTo(_ p: CGPoint) {
        let dx = end.x - start.x, dy = end.y - start.y, len2 = dx * dx + dy * dy
        guard len2 > 1 else { return }
        let x = p.x - (start.x + end.x) / 2, y = p.y - (start.y + end.y) / 2
        bend = CGPoint(x: min(2, max(-2, (x * dx + y * dy) / len2)), y: min(2, max(-2, (y * dx - x * dy) / len2)))
    }
    /// 화살표의 방향을 뒤집는다. 휜 모양은 그대로다.
    mutating func flip() { (start, end) = (end, start); bend = CGPoint(x: -bend.x, y: -bend.y) }
    private var control: CGPoint {
        guard isCurved else { return CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
        let m = middle
        return CGPoint(x: 2 * m.x - (start.x + end.x) / 2, y: 2 * m.y - (start.y + end.y) / 2)
    }
    /// 선을 따라 t(0~1) 위치의 점.
    func along(_ t: CGFloat) -> CGPoint {
        let c = control, u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * c.x + t * t * end.x, y: u * u * start.y + 2 * u * t * c.y + t * t * end.y)
    }
    /// 선 전체. 화살촉에 가릴 만큼은 a, b로 잘라 낸다.
    func shaft(_ a: CGFloat = 0, _ b: CGFloat = 1) -> CGPath {
        let p = CGMutablePath()
        p.move(to: along(a))
        for i in 1...(isCurved ? 32 : 1) { p.addLine(to: along(a + (b - a) * CGFloat(i) / (isCurved ? 32 : 1))) }
        return p
    }

    /// 맞춤에 쓰는 테두리. 선 굵기는 빼고 모양만 본다.
    var snapRect: CGRect { [.counter, .text].contains(tool) ? body : tool == .pen || isStroke || isCurved ? bounds : rect }

    /// 크기를 바꾸는 손잡이. 선은 양 끝(곡선은 가운데도), 상자 모양은 네 모서리, 글은 양옆(폭)과 네 모서리(글자 크기), 글 상자는 꼬리도.
    var handles: [CGPoint] {
        if isLine { return isCurved ? [start, end, middle] : [start, end] }
        if tool == .text { let b = textBox
            return [CGPoint(x: b.maxX, y: b.midY), CGPoint(x: b.minX, y: b.midY),
                    CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)] + (isBox ? [hasTail ? tip : CGPoint(x: b.midX, y: b.minY)] : [])
        }
        if !points.isEmpty { return [] }
        switch tool {
        // 꼬리가 없으면 오른쪽 아래 모서리에서 꺼낸다.
        case .counter: return [hasTail ? tip : CGPoint(x: disc.maxX + rimWidth, y: disc.minY - rimWidth)]
        case .rect, .ellipse, .highlight, .pixelate, .spotlight, .image:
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

    // MARK: 글자

    /// 한글에는 둥근 글꼴이 없어서, 조금 가는 글자의 둘레를 둥글게 덧그려 둥글고 도톰하게 만든다.
    static func font(_ kind: Int, _ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: kind == 1 ? .medium : .bold)
        guard kind > 0, let d = base.fontDescriptor.withDesign(kind == 1 ? .rounded : .monospaced) else { return base }
        return NSFont(descriptor: d, size: size) ?? base
    }
    static let roundness: CGFloat = 0.06
    /// 입력 칸과 그림이 같은 줄 간격을 쓴다.
    var lineHeight: CGFloat { (fontSize * 1.28).rounded(.up) }
    static let inkFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    /// 접힌 줄과 각 줄의 기준선 시작점. 첫 줄의 기준선이 start다.
    var lines: [(line: CTLine, at: CGPoint)] {
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font(font, fontSize), Self.inkFromContext: true]
        var out: [(CTLine, CGPoint)] = []
        for paragraph in text.components(separatedBy: "\n") {
            let string = NSAttributedString(string: paragraph.isEmpty ? " " : paragraph, attributes: attributes)
            let setter = CTTypesetterCreateWithAttributedString(string)
            var i = 0
            repeat {
                let n = wrap > 0 ? max(1, CTTypesetterSuggestLineBreak(setter, i, Double(max(wrap, fontSize)))) : string.length
                out.append((CTTypesetterCreateLine(setter, CFRange(location: i, length: n)), CGPoint(x: start.x, y: start.y - CGFloat(out.count) * lineHeight)))
                i += n
            } while i < string.length
        }
        return out
    }
    /// 글자가 차지하는 자리. 상자 모양이면 상자까지.
    var textBox: CGRect {
        let l = lines, f = Self.font(font, fontSize)
        var w = l.map { CTLineGetTypographicBounds($0.line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0.line) }.max() ?? 0
        if wrap > 0 { w = max(w, Double(wrap)) }
        let bottom = start.y - CGFloat(l.count - 1) * lineHeight + f.descender
        let r = CGRect(x: start.x, y: bottom, width: CGFloat(w), height: start.y + f.ascender - bottom)
        return style == 2 ? r.insetBy(dx: -fontSize * 0.36, dy: -fontSize * 0.14) : r
    }
    /// 상자 모양에서 글자 옆으로 남는 자리.
    var boxPad: CGFloat { style == 2 ? fontSize * 0.36 : 0 }
    /// 글이 접히는 폭을 바꾼다. 왼쪽을 끌면 오른쪽 끝이 제자리에 있다.
    func wrapped(to x: CGFloat, left: Bool) -> Mark {
        var m = self
        let aim = tip
        let right = textBox.maxX - boxPad
        m.wrap = max(fontSize * 1.5, left ? right - x - boxPad : x - start.x - boxPad)
        if left { m.start.x = right - m.wrap }
        m.keep(aim, from: self)
        return m
    }
    /// 글자 크기를 바꾼다. 접히는 폭도 같은 비율로 바뀌고 i번째 손잡이의 맞은편 모서리는 제자리에 있다.
    func resized(fontSize size: CGFloat, corner i: Int) -> Mark {
        var m = self
        let j = 2 + (i - 2 + 2) % 4, fixed = handles[j]
        m.wrap = wrap * size / fontSize
        m.width = size / 6
        let now = m.handles[j]
        m.start = CGPoint(x: m.start.x + fixed.x - now.x, y: m.start.y + fixed.y - now.y)
        m.keep(tip, from: self)
        return m
    }
    /// 글이 시작하는 자리가 바뀌어도 꼬리는 가리키던 곳에 둔다.
    private mutating func keep(_ aim: CGPoint, from old: Mark) {
        if old.tail != .zero { tail = CGPoint(x: aim.x - start.x, y: aim.y - start.y) }
    }
    /// 이 색 위에 놓아도 읽히는 색.
    static func contrast(_ c: CGColor) -> CGColor {
        let v = c.components ?? [0, 0, 0], l = v.count >= 3 ? 0.299 * v[0] + 0.587 * v[1] + 0.114 * v[2] : v[0]
        return l > 0.62 ? CGColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    var bounds: CGRect {
        switch tool {
        case .text:
            return (hasTail ? textBox.union(boxPath.boundingBoxOfPath) : textBox).insetBy(dx: -rimWidth, dy: -rimWidth)
        case .counter:
            return (hasTail ? disc.union(counterPath().boundingBoxOfPath) : disc).insetBy(dx: -rimWidth, dy: -rimWidth)
        case _ where isStroke:
            return penPath.boundingBoxOfPath.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        case .arrow where isCurved:
            return shaft().boundingBoxOfPath.insetBy(dx: -width, dy: -width)
        case .highlight, .pixelate, .spotlight, .image: return rect
        default: return rect.insetBy(dx: -width, dy: -width)
        }
    }

    /// 속이 빈 사각형과 원인지. 안쪽에 다른 표시를 그리는 일이 많아 테두리로 잡는다.
    var isHollow: Bool { (tool == .rect || tool == .ellipse) && !filled }
    /// slack은 둘레에 더해 주는 여유. inside가 false면 속이 빈 표시는 테두리만 잡힌다.
    func hit(_ p: CGPoint, slack: CGFloat = 6, inside: Bool = true) -> Bool {
        func near(_ a: CGPoint, _ b: CGPoint, _ reach: CGFloat) -> Bool {
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy) < reach
        }
        if isCurved { return (0..<16).contains { near(along(CGFloat($0) / 16), along(CGFloat($0 + 1) / 16), width * 2 + slack) } }
        if isLine { return near(start, end, width * 2 + slack) }
        if isStroke { return zip(points, points.dropFirst()).contains { near($0, $1, strokeWidth / 2 + width / 2 + slack) } }
        if !bands.isEmpty { return bands.contains { $0.contains(p) } }
        if hasTail { return body.insetBy(dx: -slack, dy: -slack).contains(p) || near(tailRoot, tip, width * 0.8 + slack) || badgePath.contains(p) }
        if isHollow, !inside {
            let d = width / 2 + slack, r = rect, outer = r.insetBy(dx: -d, dy: -d), inner = r.width > d * 2 && r.height > d * 2 ? r.insetBy(dx: d, dy: d) : .null
            if tool == .rect { return outer.contains(p) && !(!inner.isNull && inner.contains(p)) }
            func within(_ e: CGRect) -> Bool { let x = (p.x - e.midX) / (e.width / 2), y = (p.y - e.midY) / (e.height / 2); return x * x + y * y <= 1 }
            return within(outer) && !(!inner.isNull && within(inner))
        }
        return bounds.insetBy(dx: -slack, dy: -slack).contains(p)
    }
}

/// 이미지 픽셀 좌표(왼쪽 아래 원점)로 편집 내용을 보관한다. 화면 표시와 내보내기가 같은 draw를 쓴다.
struct Drawing: Equatable {
    var marks: [Mark] = []
    var crop: CGRect?
    var stage = Stage()
    /// 원본에서 쓰는 부분. 자른 뒤 이미지를 붙이면 정해진다.
    var cut: CGRect?
    /// 이미지를 합쳐서 생긴 빈 곳을 바탕색으로 채운다. 끄면 투명하다.
    var fillsGaps = true
    /// 스포트라이트 바깥을 어둡게 하는 정도.
    var dim: CGFloat = 0.6

    static let solid = 100
    static func colors(_ i: Int, solid c: [CGFloat]) -> [CGColor] {
        if backdrops.indices.contains(i) { return pair(backdrops[i].from, backdrops[i].to) }
        let color = CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
        return [color, color]
    }
    // 배경 설정의 지름길
    var backdrop: Int? { get { stage.backdrop } set { stage.backdrop = newValue } }
    var solidColor: [CGFloat] { get { stage.solidColor } set { stage.solidColor = newValue } }
    var padding: CGFloat { get { stage.padding } set { stage.padding = newValue } }
    var corner: CGFloat { get { stage.corner } set { stage.corner = newValue } }
    var shadow: CGFloat { get { stage.shadow } set { stage.shadow = newValue } }

    private static func pair(_ a: Int, _ b: Int) -> [CGColor] { [rgb(a), rgb(b)] }
    private static func rgb(_ v: Int) -> CGColor {
        let r = CGFloat((v >> 16) & 255), g = CGFloat((v >> 8) & 255), b = CGFloat(v & 255)
        return CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
    /// 번호가 파일에 저장되므로 뒤에만 덧붙인다.
    static let backdrops: [(name: String, from: Int, to: Int)] = [
        ("바다", 0x2973F2, 0x59D9D9),
        ("노을", 0xFA7359, 0xFAC766),
        ("숲", 0x146659, 0x99D173),
        ("먹", 0x1A1C24, 0x52596B),
        ("복숭아", 0xFFB199, 0xFFE3C4), ("라벤더", 0x8E7CF0, 0xE3B8F5), ("새벽", 0x2B2E6B, 0xD86B9C), ("민트", 0x3FBFA3, 0xCFF3DC),
        ("하늘", 0x8EC5FF, 0xE6F1FF), ("장미", 0xD9366B, 0xFF9FA8), ("모래", 0xCDB79E, 0xF3EADB), ("안개", 0xC3CBD6, 0xF1F3F7),
    ]
}

final class Renderer {
    let base: CGImage
    /// 덩어리마다 평균 낸 작은 이미지. 세기별로 한 번만 만든다.
    private var averaged: [String: CGImage] = [:]
    var edges: [String: Edge] = [:], blurred: [String: CGImage] = [:]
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
        var wanted: [(CGImage, CGFloat)] = [(base, full.width * scale)]
        for m in inserts { wanted.append((m.insert!.image, m.rect.width / m.part.width * scale)) }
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
        let inserts = d.marks.compactMap { $0.insert?.image }
        guard !inserts.isEmpty else { return }
        for i in [base] + inserts { _ = mini(i) }
        _ = gapColor
    }

    /// 원본 글자를 되살리기 어렵도록 덩어리마다 평균만 남긴다. 가장 약하게 해도 글자가 읽히지 않는 크기에서 시작한다.
    private func average(_ strength: CGFloat, _ d: Drawing) -> CGImage {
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
            ctx.setShadow(offset: .zero, blur: min(l.card.width, l.card.height) * 0.06 * hypot(ctx.ctm.a, ctx.ctm.b), color: CGColor(gray: 0, alpha: l.shadow))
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
        // 모자이크는 항상 가장 아래에 깔아 다른 표시를 가리지 않는다.
        for m in d.marks where m.tool == .pixelate {
            ctx.saveGState()
            ctx.clip(to: m.rect)
            if m.style == 2 { ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(m.rect) } else {
                // 흐림은 평균 낸 색 사이를 부드럽게 잇는다. 원본을 흐리는 것이 아니라서 되돌릴 정보가 남지 않는다.
                ctx.interpolationQuality = m.style == 1 ? .high : .none
                ctx.draw(average(m.strength, d), in: paper(d))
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
            func paint() { if m.isLens { drawLens(i, of: d, in: ctx, at: l, from: old, depth: depth) } else { Self.paint(m, in: ctx) } }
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
        if m.shadow, m.tool.hasShadow {
            // 그림자는 변환을 따르지 않으므로 배율을 직접 곱하고, 화면과 저장본이 같도록 방향을 두지 않는다. 겹친 부분이 따로 그림자를 만들지 않게 한 장으로 묶는다.
            let k = hypot(ctx.ctm.a, ctx.ctm.b)
            ctx.setShadow(offset: .zero, blur: m.width * 1.4 * k, color: CGColor(gray: 0, alpha: 0.5))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if m.shadow, m.tool.hasShadow { ctx.endTransparencyLayer() } }
        switch m.tool {
        case .line: ctx.addPath(m.shaft()); ctx.strokePath()
        case .arrow: arrow(m, in: ctx)
        case .pen: ctx.addPath(m.penPath); ctx.strokePath()
        case .rect: if m.filled { ctx.fill(m.rect) } else { ctx.stroke(m.rect) }
        case .ellipse: if m.filled { ctx.fillEllipse(in: m.rect) } else { ctx.strokeEllipse(in: m.rect) }
        case .highlight:
            ctx.setBlendMode(.multiply); ctx.setAlpha(0.45)
            if m.isStroke { ctx.setLineWidth(m.strokeWidth); ctx.addPath(m.penPath); ctx.strokePath() } else if m.bands.isEmpty { ctx.fill(m.rect) } else {
                let path = CGMutablePath()
                for b in m.bands where b.width > 0 && b.height > 0 { let c = min(b.height * 0.16, b.width / 2); path.addRoundedRect(in: b, cornerWidth: c, cornerHeight: c) }
                ctx.addPath(path); ctx.fillPath()
            }
        case .text: text(m, in: ctx)
        case .counter: counter(m, in: ctx)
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
        ctx.addPath(m.shaft(first, last)); ctx.strokePath()
        tip(1, last)
        if m.style == 2 { tip(0, first) }
    }

    private static func text(_ m: Mark, in ctx: CGContext) {
        let ink = m.style == 2 ? Mark.contrast(m.color) : m.color, lines = m.lines
        if m.style == 2 {
            let path = m.boxPath
            if m.rim {
                ctx.setStrokeColor(m.rimColor); ctx.setLineWidth(m.rimWidth * 2)
                ctx.addPath(path); ctx.strokePath()
            }
            ctx.addPath(path); ctx.fillPath()
        }
        ctx.textMatrix = .identity
        func outline(_ color: CGColor, _ width: CGFloat) {
            for l in lines { ctx.addPath(glyphs(l.line, at: l.at)) }
            ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
        }
        if m.style == 1 { outline(Mark.contrast(m.color), m.fontSize * (m.font == 1 ? 0.25 : 0.2)) }
        if m.font == 1 { outline(ink, m.fontSize * Mark.roundness) }
        ctx.setFillColor(ink)
        for l in lines { ctx.textPosition = l.at; CTLineDraw(l.line, ctx) }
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
