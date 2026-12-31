import AppKit
import CoreText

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
    /// 테두리를 긋고 안쪽을 같은 색으로 비치게 칠한다.
    var sheer = false
    /// 선과 테두리를 점선으로 긋는다.
    var dash = false
    /// 펜과 자유 형광펜은 지나간 점, 글자 줄 형광펜은 줄마다 왼쪽 아래와 오른쪽 위 점.
    var points: [CGPoint] = []
    /// 붓펜으로 그을 때 점마다의 굵기. 고른 굵기에 대한 배율이고, 모양을 나중에 바꿔도 쓰도록 펜이면 늘 적는다.
    var weights: [CGFloat] = []
    /// 도구마다의 모양. Tool.variants의 값.
    var style = 0
    /// 글꼴: 0 기본, 1 둥근, 2 고정폭.
    var font = 0
    /// 여러 줄을 맞추는 쪽: 0 왼쪽, 1 가운데, 2 오른쪽.
    var align = 0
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
    /// 넣은 이미지를 돌린 상태.
    var turn = Turn.none
    /// 포인터 그림에서 짚는 점(0~1, 왼쪽 아래 원점).
    var hot = CGPoint(x: 0, y: 1)
    /// 자르기로 잘려 나간 표시. 이미지 안에서만 보이고, 옮기면 풀려 여백과 배경 위에도 보인다.
    var cropped = false
    /// 돋보기의 배율.
    var zoom: CGFloat = 2
    /// 고쳐 쓴 이미지 속 글자의 원래 자리를 덮는 바탕. 글을 옮겨도 제자리에 있다.
    var patch: Patch?
    /// 원래 글자에 맞춘 굵기. 없으면 도구의 굵기로 쓴다.
    var heft: CGFloat?
    /// 쓰는 동안 바탕만 그린다. 글자는 입력 칸이 보여 준다.
    var bare = false
    /// 글자를 지우기만 해서 덮은 자리만 남은 표시.
    var erased: Bool { tool == .text && text.isEmpty && patch != nil }

    var canFill: Bool { tool.canFill }
    /// 점선으로 그릴 수 있는 모양인지. 날렵한 화살표는 선이 아니라 한 덩어리다.
    var canDash: Bool { tool.canDash && !(tool == .arrow && style == 3) }
    /// 둥근 모서리의 반지름. 굵기를 따라 커지되 작은 사각형이 알약이 되지 않게 짧은 변에 맞춘다.
    var corner: CGFloat { tool == .rect && style == 1 ? min(min(rect.width, rect.height) * 0.28, width * 3.2) : 0 }
    /// 사각형과 타원의 윤곽.
    var outline: CGPath {
        let c = corner
        return tool == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : c > 0 ? CGPath(roundedRect: rect, cornerWidth: c, cornerHeight: c, transform: nil) : CGPath(rect: rect, transform: nil)
    }
    var isDashed: Bool { dash && canDash && !(canFill && (filled || sheer)) }
    var isLine: Bool { tool == .line || tool == .arrow }
    var isCurved: Bool { tool == .arrow && style == 1 }
    /// 손으로 그은 선인지.
    var isStroke: Bool { tool == .pen || tool == .highlight && style == 1 }
    var strokeWidth: CGFloat { tool == .highlight ? width * 5 : isMarker ? width * 4 : isBrush ? width * Nib.thick : width }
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
        if erased { return [] }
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
        case .pointer: return [pointerGrip]
        default: return []
        }
    }
    /// i번째 손잡이를 끌 때 움직이지 않는 점.
    func anchor(for i: Int) -> CGPoint { isLine ? handles[1 - i] : handles[(i + 2) % 4] }

    func copy() -> Mark { var m = self; m.id = UUID(); m.patch = nil; return m }

    mutating func offset(_ dx: CGFloat, _ dy: CGFloat) {
        if erased { return }   // 덮은 자리는 옮길 것이 없다.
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
    static func font(_ kind: Int, _ size: CGFloat, _ heft: CGFloat? = nil) -> NSFont {
        if kind == 3, let f = NSFont(name: "AppleMyungjo", size: size) { return f }
        let base = NSFont.systemFont(ofSize: size, weight: heft.map { NSFont.Weight($0) } ?? (kind == 1 ? .medium : .bold))
        guard kind > 0, let d = base.fontDescriptor.withDesign(kind == 1 ? .rounded : .monospaced) else { return base }
        return NSFont(descriptor: d, size: size) ?? base
    }
    var face: NSFont { Self.font(font, fontSize, heft) }
    static let roundness: CGFloat = 0.06
    /// 입력 칸과 그림이 같은 줄 간격을 쓴다.
    var lineHeight: CGFloat { (fontSize * 1.28).rounded(.up) }
    static let inkFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    /// 접힌 줄과 각 줄의 기준선 시작점. 첫 줄의 기준선이 start다.
    var lines: [(line: CTLine, at: CGPoint)] {
        let attributes: [NSAttributedString.Key: Any] = [.font: face, Self.inkFromContext: true]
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
        guard align > 0, out.count > 1 || wrap > 0 else { return out }
        func long(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(l)) }
        let all = max(wrap, out.map { long($0.0) }.max() ?? 0)
        return out.map { ($0.0, CGPoint(x: $0.1.x + (all - long($0.0)) * (align == 1 ? 0.5 : 1), y: $0.1.y)) }
    }
    /// 글자가 차지하는 자리. 상자 모양이면 상자까지.
    var textBox: CGRect {
        if erased, let patch { return patch.rect }
        if style == 5, let first = keys.first?.box {
            let all = keys.reduce(first) { $0.union($1.box) }
            return CGRect(x: start.x, y: all.minY, width: max(wrap, all.maxX - start.x), height: start.y + fontSize * 1.14 - all.minY)
        }
        let l = lines, f = face
        var w = l.map { CTLineGetTypographicBounds($0.line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0.line) }.max() ?? 0
        if wrap > 0 { w = max(w, Double(wrap)) }
        let bottom = start.y - CGFloat(l.count - 1) * lineHeight + f.descender
        let r = CGRect(x: start.x, y: bottom, width: CGFloat(w), height: start.y + f.ascender - bottom)
        return r.insetBy(dx: -boxPad, dy: isBox ? -fontSize * 0.14 : style == 3 ? -fontSize * 0.05 : 0)
    }
    /// 상자 모양에서 글자 옆으로 남는 자리.
    /// 자판 모양으로 그릴 토막들. 단축키가 하나도 없으면 줄마다 글 전체가 자판 하나다.
    var keys: [(text: String, cap: Bool, box: CGRect)] {
        let tall = fontSize * 1.56, step = fontSize * 1.8, f = face, capFont = Self.capFont(fontSize)
        func plain(_ r: NoteRun) -> Bool { if case .text = r { true } else { false } }
        let rows = text.components(separatedBy: "\n").map { NoteRun.parse($0) }, bare = rows.allSatisfy { $0.allSatisfy(plain) }
        var out: [[(text: String, cap: Bool, box: CGRect)]] = []
        for (n, runs) in zip(text.components(separatedBy: "\n"), rows) {
            var row: [(text: String, cap: Bool, box: CGRect)] = [], x: CGFloat = 0
            func put(_ s: String, _ cap: Bool, gap: CGFloat) {
                let w = (s as NSString).size(withAttributes: [.font: cap ? capFont : f]).width, wide = cap ? max(tall, w + fontSize * 0.8) : w
                if wrap > 0, x > 0, x + gap + wide > max(wrap, fontSize) { out.append(row); row = []; x = 0 }
                if x > 0 { x += gap }
                row.append((s, cap, CGRect(x: x, y: 0, width: wide, height: tall))); x += wide
            }
            if bare { let t = n.trimmingCharacters(in: .whitespaces); if !t.isEmpty { put(t, true, gap: 0) } } else {
                for r in runs {
                    switch r {
                    case .key(let s): put(s, true, gap: fontSize * (row.last?.cap == true ? 0.2 : 0.32))
                    case .text(let s):   // 폭을 정했으면 낱말마다 접힌다.
                        let words = wrap > 0 ? s.split(separator: " ").map(String.init) : [s.trimmingCharacters(in: .whitespaces)]
                        for w in words where !w.isEmpty { put(w, false, gap: fontSize * 0.3) }
                    }
                }
            }
            out.append(row)
        }
        let all = max(wrap, out.map { $0.last?.box.maxX ?? 0 }.max() ?? 0)
        return out.enumerated().flatMap { i, row in
            let dx = start.x + (all - (row.last?.box.maxX ?? 0)) * CGFloat(align) / 2, y = start.y - fontSize * 0.42 - CGFloat(i) * step
            return row.map { ($0.text, $0.cap, $0.box.offsetBy(dx: dx, dy: y)) }
        }
    }
    static func capFont(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size * 0.86, weight: .semibold) }
    /// 글자의 색.
    var ink: CGColor { style == 2 ? Self.contrast(color) : style == 3 ? CGColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1) : color }
    var isBold: Bool { (heft ?? 1) >= 0.3 }
    /// 글자 둘레를 덧그리는 굵기. 둥근 서체는 둥글게, 굵은 글자가 따로 없는 명조는 도톰하게.
    var plump: CGFloat { font == 1 ? Self.roundness : font == 3 && isBold ? 0.035 : 0 }
    var boxPad: CGFloat { isBox ? fontSize * 0.36 : style == 3 ? fontSize * 0.18 : 0 }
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
            // 외곽선도 글자 밖으로 나간 만큼 자리로 친다.
            let edge = max(rimWidth, style == 1 ? fontSize * (font == 1 ? 0.125 : 0.1) : 0)
            return (hasTail ? textBox.union(boxPath.boundingBoxOfPath) : textBox).insetBy(dx: -edge, dy: -edge)
        case .counter:
            return (hasTail ? disc.union(counterPath().boundingBoxOfPath) : disc).insetBy(dx: -rimWidth, dy: -rimWidth)
        case _ where isStroke:
            return penPath.boundingBoxOfPath.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        case .arrow where isCurved:
            return shaft().boundingBoxOfPath.insetBy(dx: -width, dy: -width)
        case .highlight, .pixelate, .spotlight, .image, .pointer: return rect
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
    /// 원본을 돌리고 뒤집은 상태. 표시와 자른 곳의 좌표는 돌린 뒤의 것이다.
    var turn = Turn.none
    /// 돌린 원본을 시계 방향으로 더 기울인 각도(도). 표시의 좌표는 기울인 뒤의 것이다.
    var tilt: CGFloat = 0
    /// 스포트라이트 바깥을 어둡게 하는 정도.
    var dim: CGFloat = 0.6
    /// 이미지에 입힌 빛과 색. 그 위에 그린 표시는 바뀌지 않는다.
    var tone = Tone()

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
        (L("바다"), 0x2973F2, 0x59D9D9),
        (L("노을"), 0xFA7359, 0xFAC766),
        (L("숲"), 0x146659, 0x99D173),
        (L("먹"), 0x1A1C24, 0x52596B),
        (L("복숭아"), 0xFFB199, 0xFFE3C4), (L("라벤더"), 0x8E7CF0, 0xE3B8F5), (L("새벽"), 0x2B2E6B, 0xD86B9C), (L("민트"), 0x3FBFA3, 0xCFF3DC),
        (L("하늘"), 0x8EC5FF, 0xE6F1FF), (L("장미"), 0xD9366B, 0xFF9FA8), (L("모래"), 0xCDB79E, 0xF3EADB), (L("안개"), 0xC3CBD6, 0xF1F3F7),
    ]
}
