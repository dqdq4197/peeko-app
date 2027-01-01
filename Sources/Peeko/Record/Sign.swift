import AppKit
import CoreImage
import SwiftUI

/// 영상 위에 그리는 표시. 때는 원본의 때, 자리는 원본 화면의 0~1(왼쪽 위 기준)로 잰다.
struct Sign: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case arrow, box, spot, veil
        var name: String { switch self { case .arrow: L("화살표"); case .box: L("상자"); case .spot: L("강조"); case .veil: L("가리기") } }
        var symbol: String { switch self { case .arrow: "arrow.up.right"; case .box: "rectangle"; case .spot: "circle.dashed"; case .veil: "square.grid.3x3.fill" } }
        /// 색과 굵기가 있는지.
        var inked: Bool { self == .arrow || self == .box }
        /// 그리는 차례. 가린 것 위에 나머지를 얹는다.
        var rank: Int { switch self { case .veil: 0; case .spot: 1; case .box: 2; case .arrow: 3 } }
    }
    enum Cover: String, Codable, CaseIterable {
        case mosaic, blur, solid
        var name: String { switch self { case .mosaic: L("모자이크"); case .blur: L("흐림"); case .solid: L("검게") } }
    }
    /// 다음에 넣는 것도 이어서 쓰는 모양.
    struct Look: Codable, Equatable {
        /// 색의 차례와 굵기(0~2).
        var ink = 0, width = 1
        var round = false, dim = 0.55, cover = Cover.mosaic
        var checked: Look { var l = self; l.ink = min(Sign.inks.count - 1, max(0, ink)); l.width = min(2, max(0, width)); l.dim = dim.isFinite ? min(Sign.dims.upperBound, max(Sign.dims.lowerBound, dim)) : 0.55; return l }
    }
    static let inks: [(name: String, rgb: UInt32)] = [(L("빨강"), 0xff3b30), (L("주황"), 0xff9500), (L("노랑"), 0xffd60a), (L("초록"), 0x34c759), (L("파랑"), 0x3478f6), (L("하양"), 0xffffff)]
    static let widths = [L("가늘게"), L("보통"), L("굵게‖선")], thick: [CGFloat] = [0.7, 1, 1.45], dims = 0.25...0.85
    static let usual = 2.5, shortest = 0.4, most = 200
    var id = UUID(), kind: Kind
    var start: Double, end: Double
    /// 화살표는 꼬리와 끝, 나머지는 마주 보는 두 모서리.
    var ax: Double, ay: Double, bx: Double, by: Double
    /// 자리를 정한 때. 스크롤을 따라갈 때 여기서부터 앞뒤로 센다.
    var at: Double
    /// at의 장면이 빠졌거나 다른 모양으로 놓였을 때, 자리를 정한 장면.
    var root: Root?
    var look = Look(), rides = true
    var length: Double { end - start }
    var a: CGPoint { CGPoint(x: ax, y: ay) }
    var b: CGPoint { CGPoint(x: bx, y: by) }
    var rect: CGRect { CGRect(x: min(ax, bx), y: min(ay, by), width: abs(bx - ax), height: abs(by - ay)) }
    /// 붙어 있을 내용. 화살표는 가리키는 끝, 나머지는 가운데다.
    var focus: CGPoint { kind == .arrow ? b : CGPoint(x: rect.midX, y: rect.midY) }
    /// 알아볼 수 없을 만큼 작은지.
    var tiny: Bool { kind == .arrow ? hypot(bx - ax, by - ay) < 0.02 : rect.width < 0.008 || rect.height < 0.008 }
    mutating func put(_ a: CGPoint, _ b: CGPoint) { ax = a.x; ay = a.y; bx = b.x; by = b.y }

    static func checked(_ all: [Sign], _ duration: Double) -> [Sign] {
        Array(all.compactMap { s -> Sign? in
            guard [s.start, s.end, s.at, s.ax, s.ay, s.bx, s.by].allSatisfy(\.isFinite), s.start >= 0, s.end <= duration + 0.01, s.length > 0, [s.ax, s.ay, s.bx, s.by].allSatisfy({ abs($0) < 20 }), !s.tiny else { return nil }
            var s = s; s.look = s.look.checked; s.at = min(duration, max(0, s.at)); s.root = s.root?.checked; return s
        // 나뉘어 늘어난 것까지 버리면 가린 곳이 드러난다.
        }.sorted { $0.start < $1.start }.prefix(most * 20))
    }
    /// 때가 겹치는 것을 다른 줄에 놓는다. held는 끄는 동안 제 줄에 붙잡아 둘 것.
    static func rows(_ all: [Sign], held: (id: UUID, row: Int)? = nil) -> [UUID: Int] {
        var out: [UUID: Int] = [:], taken: [[(Double, Double)]] = []
        func free(_ r: Int, _ s: Sign) -> Bool { r >= taken.count || !taken[r].contains { $0.0 < s.end - 1e-6 && $0.1 > s.start + 1e-6 } }
        func seat(_ s: Sign, _ r: Int) { while taken.count <= r { taken.append([]) }; taken[r].append((s.start, s.end)); out[s.id] = r }
        if let held, let s = all.first(where: { $0.id == held.id }) { seat(s, held.row) }
        // 처음부터 끝까지 가리는 것은 맨 아래 줄에 모여, 짧은 표시가 늘 위에 있다.
        for s in all.sorted(by: { ($0.kind == .veil ? 1 : 0, $0.start, $0.end) < ($1.kind == .veil ? 1 : 0, $1.start, $1.end) }) where out[s.id] == nil { seat(s, (0...taken.count).first { free($0, s) }!) }
        return out
    }
}

/// 그때 화면에 놓인 표시 하나. 자리는 화면의 왼쪽 위에서 잰 화소다.
struct SignSight: Equatable {
    var id: UUID, kind: Sign.Kind, look: Sign.Look, a: CGPoint, b: CGPoint
    /// 보이는 정도와 그려진 정도(0~1).
    var alpha: Double, grown: Double
    /// 원본 화면에서 차지하는 자리. 가릴 때 아래 그림을 읽는 데 쓴다.
    var part: CGRect
    /// 찾은 개인정보면 그 글의 번호.
    var word: Int?
    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)) }
}

/// 표시의 모양. 미리보기와 저장이 같은 길을 쓴다. 자리는 왼쪽 위에서 잰다.
enum SignArt {
    /// 화면 크기에 따라 정하는 길이의 단위.
    static func unit(_ card: CGSize) -> CGFloat { NoteArt.unit(card) * 0.62 }
    static func color(_ ink: Int) -> CGColor { let v = Sign.inks[min(Sign.inks.count - 1, max(0, ink))].rgb; return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    /// 흰 표시에는 어두운 테두리를 둘러야 밝은 화면에서 보인다.
    static func rim(_ ink: Int) -> CGColor { Sign.inks[ink].rgb == 0xffffff ? CGColor(gray: 0.13, alpha: 1) : CGColor(gray: 1, alpha: 1) }

    /// 선으로 그릴 길과 굵기. 속을 채우는 화살표는 끝을 둥글리려고 같은 색 선을 함께 긋는다.
    struct Ink { var path: CGPath, line: CGFloat, rim: CGFloat, fills: Bool }
    static func ink(_ s: SignSight, _ card: CGSize) -> Ink? {
        let u = unit(card) * Sign.thick[s.look.width]
        switch s.kind {
        case .arrow: return arrow(s.a, s.b, u, s.grown).map { Ink(path: $0, line: 1.1 * u, rim: 1.1 * u + 1.1 * max(u, unit(card) * 0.8), fills: true) }
        case .box:
            let r = s.rect, c = min(4 * unit(card), r.width / 2, r.height / 2)
            let whole = CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
            return Ink(path: s.grown >= 1 ? whole : Path(whole).trimmedPath(from: 0, to: max(0.001, s.grown)).cgPath, line: 1.5 * u, rim: 1.5 * u + 1.1 * max(u, unit(card) * 0.8), fills: false)
        default: return nil
        }
    }
    /// 꼬리로 갈수록 가늘고 촉의 옆이 안으로 휜 화살표.
    private static func arrow(_ from: CGPoint, _ to: CGPoint, _ u: CGFloat, _ grown: Double) -> CGPath? {
        let full = hypot(to.x - from.x, to.y - from.y), L = full * grown
        guard L > 1 else { return nil }
        // 짧으면 촉도 함께 작아져 모양이 뭉개지지 않는다.
        let k = u * min(1, L / (u * 13)), r = 1.1 * k, tip = L - r / 2, h = 8.6 * k, w = 3.9 * k - r / 2, neck = 1.5 * k - r / 2, tail = max(0.05 * k, 0.42 * k - r / 2 + 0.2 * k), b = tip - h
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r / 2, y: -tail)); p.addLine(to: CGPoint(x: b + h * 0.2, y: -neck)); p.addLine(to: CGPoint(x: b, y: -w))
        p.addQuadCurve(to: CGPoint(x: tip, y: 0), control: CGPoint(x: b + h * 0.52, y: -w * 0.46)); p.addQuadCurve(to: CGPoint(x: b, y: w), control: CGPoint(x: b + h * 0.52, y: w * 0.46))
        p.addLine(to: CGPoint(x: b + h * 0.2, y: neck)); p.addLine(to: CGPoint(x: r / 2, y: tail)); p.closeSubpath()
        var t = CGAffineTransform(translationX: from.x, y: from.y).rotated(by: atan2(to.y - from.y, to.x - from.x))
        return p.copy(using: &t)
    }
    static func hole(_ s: SignSight, _ card: CGSize) -> CGPath {
        let r = s.rect, c = min(4 * unit(card), r.width / 2, r.height / 2)
        return s.look.round ? CGPath(ellipseIn: r, transform: nil) : CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
    }
    static func corner(_ r: CGRect, _ card: CGSize) -> CGFloat { min(1.6 * unit(card), r.width / 2, r.height / 2) }
    /// 그림자가 번지는 크기와 내려오는 만큼, 진하기.
    static func shade(_ card: CGSize) -> (blur: CGFloat, down: CGFloat, alpha: CGFloat) { (2.6 * unit(card), 0.7 * unit(card), 0.36) }

    /// 가릴 때 나누는 칸의 수. 원본의 크기로 정해 확대해도 칸이 잘게 나뉘지 않는다. 잘게 나뉘면 글자를 되짚을 수 있다.
    static func grid(_ part: CGRect, _ source: CGSize) -> (x: Int, y: Int) {
        let side = NoteArt.unit(source) * 1.9
        return (min(200, max(1, Int((part.width * source.width / side).rounded()))), min(200, max(1, Int((part.height * source.height / side).rounded()))))
    }

    /// c는 왼쪽 아래에서 재는 그림이고 at은 화면이 놓인 자리. 가림막은 그리지 않는다.
    static func draw(_ all: [SignSight], _ card: CGSize, at: CGPoint, _ c: CGContext) {
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x: at.x, y: at.y + card.height); c.scaleBy(x: 1, y: -1)
        let spots = all.filter { $0.kind == .spot }
        if !spots.isEmpty {
            c.setFillColor(CGColor(gray: 0, alpha: dim(spots))); c.addPath(shadow(spots, card)); c.fillPath(using: .evenOdd)
        }
        let s = shade(card)
        for i in all.filter({ $0.kind.inked }).sorted(by: { $0.kind.rank < $1.kind.rank }) {
            guard let k = ink(i, card) else { continue }
            c.saveGState(); c.setAlpha(i.alpha); c.setLineJoin(.round); c.setLineCap(.round)
            // 그림자의 방향은 뒤집은 자리와 상관없이 아래에서 위로 잰다.
            c.setShadow(offset: CGSize(width: 0, height: -s.down), blur: s.blur, color: CGColor(gray: 0, alpha: s.alpha))
            c.beginTransparencyLayer(auxiliaryInfo: nil); c.setShadow(offset: .zero, blur: 0, color: nil)
            c.setStrokeColor(rim(i.look.ink)); c.setLineWidth(k.rim); c.addPath(k.path); c.strokePath()
            c.setStrokeColor(color(i.look.ink)); c.setFillColor(color(i.look.ink)); c.setLineWidth(k.line); c.addPath(k.path); c.drawPath(using: k.fills ? .fillStroke : .stroke)
            c.endTransparencyLayer(); c.restoreGState()
        }
    }
    static func dim(_ spots: [SignSight]) -> Double { spots.map { $0.alpha * $0.look.dim }.max() ?? 0 }
    /// 어둡게 덮을 곳. 밝은 곳이 겹쳐도 다시 어두워지지 않게 하나로 합친다. 함께 있는 것은 제 가운데에서 열리고 닫힌다.
    static func shadow(_ spots: [SignSight], _ card: CGSize) -> CGPath {
        var holes: CGPath?
        for s in spots {
            var p = hole(s, card)
            if spots.count > 1, s.alpha < 1 { let r = s.rect; var t = CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: max(0.001, s.alpha), y: max(0.001, s.alpha)).translatedBy(x: -r.midX, y: -r.midY); p = p.copy(using: &t) ?? p }
            holes = holes.map { $0.union(p) } ?? p
        }
        let out = CGMutablePath(); out.addRect(CGRect(origin: .zero, size: card).insetBy(dx: -2, dy: -2))
        if let holes { out.addPath(holes.intersection(CGPath(rect: CGRect(origin: .zero, size: card), transform: nil))) }
        return out
    }
    /// 가림막을 그린다. c는 왼쪽 위가 0이 되게 뒤집어 둔 그림이다.
    static func cover(_ s: SignSight, _ blocks: CGImage?, _ card: CGSize, _ c: CGContext) {
        let r = s.rect, k = corner(r, card)
        c.saveGState(); defer { c.restoreGState() }
        c.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)); c.clip()
        c.setFillColor(CGColor(gray: 0.07, alpha: 1)); c.fill(r)
        guard let blocks, s.look.cover != .solid else { return }
        c.interpolationQuality = s.look.cover == .blur ? .medium : .none
        c.translateBy(x: 0, y: r.minY + r.maxY); c.scaleBy(x: 1, y: -1); c.draw(blocks, in: r)
    }
}

/// 저장할 때 얹는 표시. 때는 이은 때로 받아 원본의 때로 바꾼다.
struct SignFilm: @unchecked Sendable {
    struct Item: Equatable { var sign: Sign, ride: Ride, from: Double, to: Double, word: Int? = nil }
    static let rise = 0.32, fall = 0.2
    let items: [Item], reel: Reel, card: CGSize, source: CGSize
    var still = false
    /// 살펴본 것과 다른 파일의 화면에 그릴 때, 두 파일의 장면이 어긋날 수 있는 만큼.
    var slack = 0.0
    private let space: CGColorSpace, context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false]), memo = Memo()
    private final class Memo: @unchecked Sendable { var key: [SignSight] = [], image: CIImage? }

    init?(_ items: [Item], reel: Reel, card: CGSize, source: CGSize, space: CGColorSpace, still: Bool = false, slack: Double = 0) {
        guard !items.isEmpty else { return nil }
        self.items = items.sorted { $0.sign.kind.rank < $1.sign.kind.rank }; self.reel = reel; self.card = card; self.source = source; self.space = space; self.still = still; self.slack = slack
    }
    /// 그때 보이는 표시. live가 아니면 멈춰 놓고 고치는 중이라 다 그려진 모습이다.
    /// slack은 장면이 조금 늦거나 이르게 보일 수 있는 미리보기에서 가림막이 덮고 있을 동안이다.
    static func shown(_ items: [Item], _ u: Double, _ t: Double, view v: CGRect, card: CGSize, source: CGSize, live: Bool = true, still: Bool = false, slack: Double = 0) -> [SignSight] {
        items.compactMap { i in
            let s = i.sign, near = slack > 0 && s.kind == .veil && t >= s.start - slack && t < s.end + slack
            guard near || u >= i.from - 1e-6 && u < i.to else { return nil }
            let spot = s.rides ? i.ride.at(t) : Ride.Spot()
            var alpha = 1.0, grown = 1.0
            if live, !still, s.kind != .veil {
                let x = min(1, (u - i.from) / rise), out = Zoom.ease(min(1, (i.to - u) / fall))
                alpha = min(s.kind.inked ? min(1, x * 5) : Zoom.ease(x), out); grown = s.kind.inked ? 1 - pow(1 - x, 3) : 1
            }
            var a = s.a, b = s.b; a.y += spot.y; b.y += spot.y
            var r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            if let p = spot.pane, spot.y != 0 {
                // 스크롤되는 곳을 벗어나면 함께 사라진다. 가림막은 조금이라도 보일 수 있으면 남는다.
                let in_ = min(r.maxY, p.upperBound) - max(r.minY, p.lowerBound), tall = min(max(r.height, 0.004), p.upperBound - p.lowerBound)
                if s.kind == .veil { guard in_ > -0.004 else { return nil } } else { let k = s.kind == .arrow ? (p.contains(b.y) ? 1 : 0) : min(1, max(0, in_ / tall) * 1.6); guard k > 0.02 else { return nil }; alpha *= k }
            }
            if s.kind == .veil, s.rides, !(i.ride.isStill) {
                if slack > 0 { let ys = [i.ride.at(t - slack).y, spot.y, i.ride.at(t + slack).y]; let lo = ys.min()! - spot.y, hi = ys.max()! - spot.y; r.origin.y += lo; r.size.height += hi - lo }
                r = r.insetBy(dx: 0, dy: -0.002)
                a = r.origin; b = CGPoint(x: r.maxX, y: r.maxY)
            }
            func put(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - v.minX) / v.width * card.width, y: (p.y - v.minY) / v.height * card.height) }
            let out = SignSight(id: s.id, kind: s.kind, look: s.look, a: put(a), b: put(b), alpha: alpha, grown: grown, part: r, word: i.word)
            // 화면 밖에 있으면 그리지 않는다. 스포트라이트는 비출 곳이 없으면 어둡게 하지도 않는다.
            return alpha > 0.002 && out.rect.insetBy(dx: -card.width * 0.05, dy: -card.width * 0.05).intersects(CGRect(origin: .zero, size: card)) ? out : nil
        }
    }
    /// ahead는 한 칸에 담기는 장면이 이보다 조금 뒤에 나온 것일 수 있는 만큼. 그 장면에서 움직인 자리를 써야 한 장면도 어긋나지 않는다.
    func shown(_ u: Double, view: CGRect, ahead: Double = 0) -> [SignSight] { Self.shown(items, u, reel.source(min(reel.total, u + ahead)), view: view, card: card, source: source, still: still, slack: slack) }

    /// 왼쪽 아래가 0인 화면 그림에 얹는다.
    func lay(_ all: [SignSight], over under: CIImage) -> CIImage {
        guard !all.isEmpty else { return under }
        let whole = CGRect(origin: .zero, size: card)
        var out = under
        for s in all where s.kind == .veil {
            let r = s.rect.integral, box = CGRect(x: r.minX, y: card.height - r.maxY, width: r.width, height: r.height), open = box.intersection(whole)
            guard !open.isNull, open.width >= 1, open.height >= 1 else { continue }
            let blocks = s.look.cover == .solid ? nil : blocks(out, s, open)
            guard let c = bitmap(open.size) else { continue }
            c.translateBy(x: -open.minX, y: card.height - open.minY); c.scaleBy(x: 1, y: -1)
            SignArt.cover(s, blocks, card, c)
            if let i = c.makeImage() { out = CIImage(cgImage: i, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: open.minX, y: open.minY)).composited(over: out).cropped(to: whole) }
        }
        let rest = all.filter { $0.kind != .veil }
        guard !rest.isEmpty else { return out }
        if memo.key != rest || memo.image == nil {
            guard let c = bitmap(card) else { return out }
            SignArt.draw(rest, card, at: .zero, c)
            memo.key = rest; memo.image = c.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
        }
        return memo.image.map { $0.composited(over: out).cropped(to: whole) } ?? out
    }
    private func bitmap(_ s: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(s.width.rounded(.up)), height: Int(s.height.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
    /// 가릴 곳의 그림을 읽어 칸마다 평균을 낸다. open은 그 가운데 화면에 있는 곳(왼쪽 아래 기준).
    private func blocks(_ under: CIImage, _ s: SignSight, _ open: CGRect) -> CGImage? {
        let w = Int(open.width), h = Int(open.height), row = w * 4
        var d = [UInt8](repeating: 0, count: row * h)
        d.withUnsafeMutableBytes { context.render(under, toBitmap: $0.baseAddress!, rowBytes: row, bounds: open, format: .BGRA8, colorSpace: nil) }
        return average(d, w, h, row, s, open)
    }
    private func average(_ d: [UInt8], _ w: Int, _ h: Int, _ row: Int, _ s: SignSight, _ open: CGRect) -> CGImage? {
        let r = s.rect, top = card.height - open.maxY, n = SignArt.grid(s.part, source)
        func edge(_ k: Int, _ n: Int, _ lo: CGFloat, _ len: CGFloat, _ from: CGFloat, _ most: Int) -> Int { min(most, max(0, Int((lo + len * CGFloat(k) / CGFloat(n) - from).rounded()))) }
        // 화면 밖으로 나간 칸은 가장 가까운 칸의 색을 쓴다. 어두운 색을 넣으면 흐릴 때 화면 끝이 검게 번진다.
        func seen(_ n: Int, _ edge: (Int) -> Int) -> ClosedRange<Int> { let a = (0..<n).filter { edge($0) < edge($0 + 1) }; return (a.first ?? 0)...(a.last ?? 0) }
        let across = seen(n.x) { edge($0, n.x, r.minX, r.width, open.minX, w) }, down = seen(n.y) { edge($0, n.y, r.minY, r.height, top, h) }
        return Blocks.make(n.x, n.y, space, soft: s.look.cover == .blur) { x, y in
            let x = min(across.upperBound, max(across.lowerBound, x)), y = min(down.upperBound, max(down.lowerBound, y))
            let x0 = edge(x, n.x, r.minX, r.width, open.minX, w), x1 = edge(x + 1, n.x, r.minX, r.width, open.minX, w), y0 = edge(y, n.y, r.minY, r.height, top, h), y1 = edge(y + 1, n.y, r.minY, r.height, top, h)
            var sum = (0, 0, 0), c = 0
            for yy in y0..<max(y0, y1) { for xx in x0..<max(x0, x1) { let i = yy * row + xx * 4; sum.0 += Int(d[i + 2]); sum.1 += Int(d[i + 1]); sum.2 += Int(d[i]); c += 1 } }
            return c == 0 ? (18, 18, 18) : (UInt8(sum.0 / c), UInt8(sum.1 / c), UInt8(sum.2 / c))
        }
    }
    /// 왼쪽 아래에서 재는 그림의 at 자리에 얹는다. GIF가 쓴다.
    func paint(_ u: Double, view: CGRect, at: CGRect, _ c: CGContext) {
        let all = shown(u, view: view, ahead: 1e-3); guard !all.isEmpty else { return }
        let veils = all.filter { $0.kind == .veil }
        if !veils.isEmpty, let now = c.makeImage() {
            let h = CGFloat(now.height), all = CGRect(origin: .zero, size: card)
            for s in veils {
                let r = s.rect.integral, open = CGRect(x: r.minX, y: card.height - r.maxY, width: r.width, height: r.height).intersection(all)
                guard !open.isNull, open.width >= 1, open.height >= 1 else { continue }
                var blocks: CGImage?
                if s.look.cover != .solid, let g = bitmap(open.size), let part = now.cropping(to: CGRect(x: at.minX + open.minX, y: h - at.minY - open.maxY, width: open.width, height: open.height)) {
                    g.draw(part, in: CGRect(origin: .zero, size: open.size))
                    if let p = g.data { blocks = average(Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: g.bytesPerRow * g.height)), Int(open.width), Int(open.height), g.bytesPerRow, s, open) }
                }
                c.saveGState(); c.translateBy(x: at.minX, y: at.minY + card.height); c.scaleBy(x: 1, y: -1); SignArt.cover(s, blocks, card, c); c.restoreGState()
            }
        }
        SignArt.draw(all.filter { $0.kind != .veil }, card, at: at.origin, c)
    }
}

/// 가릴 곳을 칸마다 한 색으로 줄인 작은 그림.
enum Blocks {
    /// soft면 칸 사이를 매끄럽게 잇는다. 칸의 색만 쓰므로 흐림도 모자이크보다 많은 것을 알려 주지 않는다.
    static func make(_ w: Int, _ h: Int, _ space: CGColorSpace, soft: Bool = false, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage? {
        guard soft else { return paint(w, h, space, color) }
        var cells = [Float](repeating: 0, count: w * h * 3)
        for y in 0..<h { for x in 0..<w { let v = color(x, y), i = (y * w + x) * 3; cells[i] = Float(v.0); cells[i + 1] = Float(v.1); cells[i + 2] = Float(v.2) } }
        // 가로와 세로를 따로 늘린다. 칸이 많으면 덜 늘려도 경계가 보이지 않는다.
        let k = max(2, min(8, 640 / max(w, h))), W = w * k, H = h * k, across = spline(w, k), down = spline(h, k)
        var wide = [Float](repeating: 0, count: W * h * 3), out = [UInt8](repeating: 0, count: W * H * 3)
        for y in 0..<h { for x in 0..<W { let s = across[x]; for c in 0..<3 {
            var v: Float = 0; for j in 0..<4 { v += cells[(y * w + s.at[j]) * 3 + c] * s.by[j] }
            wide[(y * W + x) * 3 + c] = v
        } } }
        for y in 0..<H { let s = down[y]; for i in 0..<(W * 3) {
            var v: Float = 0; for j in 0..<4 { v += wide[s.at[j] * W * 3 + i] * s.by[j] }
            out[y * W * 3 + i] = UInt8(min(255, max(0, v.rounded())))
        } }
        return paint(W, H, space) { x, y in let i = (y * W + x) * 3; return (out[i], out[i + 1], out[i + 2]) }
    }
    /// 칸 n개를 k배로 늘린 점마다 섞을 네 칸과 그 몫. 색도 기울기도 이어지는 3차 B-스플라인이라 칸의 경계가 남지 않는다.
    private static func spline(_ n: Int, _ k: Int) -> [(at: SIMD4<Int>, by: SIMD4<Float>)] {
        (0..<(n * k)).map { i in
            let p = (Float(i) + 0.5) / Float(k) - 0.5, f = p.rounded(.down), t = p - f, u = 1 - t, b = Int(f)
            func cell(_ j: Int) -> Int { min(n - 1, max(0, b + j)) }
            return (SIMD4(cell(-1), cell(0), cell(1), cell(2)), SIMD4(u * u * u, 3 * t * t * t - 6 * t * t + 4, 3 * u * u * u - 6 * u * u + 4, t * t * t) / 6)
        }
    }
    private static func paint(_ w: Int, _ h: Int, _ space: CGColorSpace, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for y in 0..<h { for x in 0..<w { let v = color(x, y), i = (y * w + x) * 4; p[i] = v.2; p[i + 1] = v.1; p[i + 2] = v.0; p[i + 3] = 255 } }
        return c.makeImage()
    }
    /// 재생기가 준 장면에서 바로 읽는다. part는 바로 세운 화면의 0~1, turn은 동영상이 돌아가 있는 만큼.
    static func read(_ b: CVPixelBuffer, _ part: CGRect, _ n: (x: Int, y: Int), soft: Bool = false, turn: CGAffineTransform = .identity) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let yy = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self), let cc = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), yr = CVPixelBufferGetBytesPerRowOfPlane(b, 0), cr = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        let own = CGRect(x: 0, y: 0, width: w, height: h), stood = own.applying(turn), back = turn.inverted()
        return make(n.x, n.y, ZoomPainter.film, soft: soft) { x, y in
            let u = CGRect(x: stood.minX + (part.minX + part.width * Double(x) / Double(n.x)) * stood.width, y: stood.minY + (part.minY + part.height * Double(y) / Double(n.y)) * stood.height, width: part.width / Double(n.x) * stood.width, height: part.height / Double(n.y) * stood.height)
            let r = u.applying(back).intersection(own)
            guard !r.isNull, r.width > 0, r.height > 0 else { return (18, 18, 18) }
            let x0 = min(w - 1, Int(r.minX)), x1 = min(w, max(x0 + 1, Int(r.maxX))), y0 = min(h - 1, Int(r.minY)), y1 = min(h, max(y0 + 1, Int(r.maxY)))
            var l = 0, cb = 0, cr2 = 0, c = 0
            for j in stride(from: y0, to: y1, by: 2) { for i in stride(from: x0, to: x1, by: 2) { l += Int(yy[j * yr + i]); let k = j / 2 * cr + i / 2 * 2; cb += Int(cc[k]); cr2 += Int(cc[k + 1]); c += 1 } }
            let Y = (Double(l) / Double(c) - 16) * 1.164, B = Double(cb) / Double(c) - 128, R = Double(cr2) / Double(c) - 128
            func v(_ d: Double) -> UInt8 { UInt8(min(255, max(0, d.rounded()))) }
            return (v(Y + 1.793 * R), v(Y - 0.213 * B - 0.533 * R), v(Y + 2.112 * B))
        }
    }
}
