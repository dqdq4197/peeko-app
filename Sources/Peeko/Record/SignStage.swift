import AppKit
import AVFoundation

extension SignSight {
    /// 화면의 p에서 잡히는지. inside면 상자의 안쪽도 잡는다. 가림막은 늘 안쪽까지 잡힌다.
    func holds(_ p: CGPoint, inside: Bool) -> Bool {
        if kind == .arrow {
            let d = CGVector(dx: b.x - a.x, dy: b.y - a.y), n = max(1, d.dx * d.dx + d.dy * d.dy), k = min(1, max(0, ((p.x - a.x) * d.dx + (p.y - a.y) * d.dy) / n))
            return hypot(a.x + d.dx * k - p.x, a.y + d.dy * k - p.y) < 11
        }
        guard rect.insetBy(dx: -7, dy: -7).contains(p) else { return false }
        return inside || kind == .veil || !rect.insetBy(dx: 7, dy: 7).contains(p)
    }
}

/// 미리보기 위의 표시. 저장할 때와 같은 길로 그린다. 가림막은 재생기가 보여 주는 장면을 읽어 칸마다의 색으로 덮는다.
@MainActor
final class SignLayers {
    /// 영상과 함께 잘리는 그림과, 그 위에 뜨는 손잡이. 둘 다 왼쪽 위에서 잰다.
    let layer = CALayer(), knobs = CALayer()
    private final class One { let host = CALayer(), rim = CAShapeLayer(), core = CAShapeLayer(); var seen: SignSight?, card = CGSize.zero, read = 0 }
    private var all: [UUID: One] = [:]
    private let dim = CAShapeLayer(), line = CAShapeLayer(), dots = (0..<4).map { _ in CALayer() }
    /// 종류마다의 층. 저장할 때와 같은 차례로 겹친다.
    private let veils = CALayer(), boxes = CALayer(), arrows = CALayer()
    private(set) var sights: [SignSight] = []
    /// 빼 놓아 가리지 않은 개인정보. 다시 누르면 가린다.
    private(set) var spared: [SignSight] = []
    private let dashes = CAShapeLayer(), hot = CAShapeLayer()
    private var output: AVPlayerItemVideoOutput?, frame: CVPixelBuffer?, reads = 0, asked = 0.0
    private weak var item: AVPlayerItem?

    init() {
        layer.isGeometryFlipped = true; knobs.isGeometryFlipped = true; knobs.zPosition = 11; knobs.isHidden = true
        dim.fillRule = .evenOdd; dim.isHidden = true
        for l in [veils, dim, boxes, arrows] { layer.addSublayer(l) }
        line.fillColor = nil; line.lineWidth = 1.5; line.strokeColor = .white; line.isHidden = true; line.shadowOpacity = 0.6; line.shadowRadius = 1.5; line.shadowOffset = .zero; knobs.addSublayer(line)
        for (l, w) in [(dashes, 1.6), (hot, 2.2)] { l.fillColor = nil; l.lineWidth = w; l.isHidden = true; layer.addSublayer(l) }
        dashes.lineDashPattern = [4, 3]; dashes.strokeColor = CGColor(srgbRed: 0.6, green: 0.62, blue: 0.66, alpha: 1); hot.strokeColor = CGColor(srgbRed: 0.2, green: 0.47, blue: 0.96, alpha: 1)
        for d in dots {
            d.bounds = CGRect(x: 0, y: 0, width: 11, height: 11); d.cornerRadius = 5.5; d.backgroundColor = .white; d.borderWidth = 2; d.borderColor = CGColor(srgbRed: 0.12, green: 0.6, blue: 0.54, alpha: 1)
            d.shadowOpacity = 0.45; d.shadowRadius = 2; d.shadowOffset = .zero; d.isHidden = true; knobs.addSublayer(d)
        }
    }
    /// 지금 보이는 손잡이의 수.
    var shown: Int { knobs.isHidden ? 0 : dots.filter { !$0.isHidden }.count }
    /// 손잡이가 있는 곳. 화살표는 꼬리와 끝, 나머지는 네 모서리다.
    static func knobs(_ s: SignSight) -> [CGPoint] {
        let r = s.rect
        return s.kind == .arrow ? [s.a, s.b] : [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    func update(_ model: MovieModel, at u: Double, _ t: Double, view: CGRect, size: CGSize, live: Bool, still: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let found = model.secretItems, items = found.on + model.signItems, box = CGRect(origin: .zero, size: size)
        if layer.frame != box { layer.frame = box }
        sights = items.isEmpty || size.width < 20 ? [] : SignFilm.shown(items, u, t, view: view, card: size, source: model.size, live: live, still: still, slack: live ? 0.034 : 0)
        let picks = model.secretOpen && model.side == .sign && model.hunt == nil && !live && !model.playing && model.progress == nil && size.width >= 20
        spared = picks ? SignFilm.shown(found.off, u, t, view: view, card: size, source: model.size, live: false) : []
        ring(dashes, spared.filter { $0.word != model.secretOver }, size)
        let over = picks ? model.secretOver.map { w in (sights + spared).filter { $0.word == w } } ?? [] : []
        ring(hot, over, size)
        // 포인터를 올린 곳은 비켜 주어, 무엇을 가렸는지 보고 정한다.
        if !over.isEmpty { sights.removeAll { $0.word != nil && $0.word == model.secretOver } }
        look(model, u, live)
        let ids = Set(sights.map(\.id))
        for (id, o) in all where !ids.contains(id) { o.host.removeFromSuperlayer(); all[id] = nil }
        let spots = sights.filter { $0.kind == .spot }
        dim.isHidden = spots.isEmpty
        if !spots.isEmpty { dim.frame = box; dim.path = SignArt.shadow(spots, size); dim.fillColor = CGColor(gray: 0, alpha: SignArt.dim(spots)) }
        for s in sights where s.kind != .spot { draw(s, size, model) }
        edge(live || model.playing || model.progress != nil || model.cropping ? nil : sights.first { $0.id == model.pickedSign })
    }
    /// 포인터가 비켜 준 것까지, 화면에 놓인 개인정보.
    func secret(at p: CGPoint, _ model: MovieModel) -> Int? {
        let all = sights.filter { $0.word != nil } + spared
        if let s = all.first(where: { $0.rect.insetBy(dx: -3, dy: -3).contains(p) }) { return s.word }
        return model.secretOver.flatMap { w in hotSpots.contains { $0.insetBy(dx: -3, dy: -3).contains(p) } ? w : nil }
    }
    private var hotSpots: [CGRect] = []
    private func ring(_ l: CAShapeLayer, _ all: [SignSight], _ card: CGSize) {
        if l === hot { hotSpots = all.map(\.rect) }
        l.isHidden = all.isEmpty; guard !all.isEmpty else { return }
        let p = CGMutablePath(); for s in all { let k = SignArt.corner(s.rect, card); p.addPath(CGPath(roundedRect: s.rect, cornerWidth: k, cornerHeight: k, transform: nil)) }
        l.path = p
    }
    private func draw(_ s: SignSight, _ card: CGSize, _ model: MovieModel) {
        let o = all[s.id] ?? { let o = One(); o.host.addSublayer(o.rim); o.host.addSublayer(o.core); for l in [o.rim, o.core] { l.lineJoin = .round; l.lineCap = .round; l.fillColor = nil }; all[s.id] = o; return o }()
        let home = s.kind == .veil ? veils : s.kind == .box ? boxes : arrows
        if o.host.superlayer !== home { home.addSublayer(o.host) }
        let fresh = s.kind == .veil && s.look.cover != .solid && o.read != reads
        guard o.seen != s || o.card != card || fresh else { return }
        let was = o.seen
        o.seen = s; o.card = card; o.read = reads
        o.host.opacity = Float(s.alpha)
        if s.kind == .veil {
            o.rim.isHidden = true; o.core.isHidden = true; o.host.shadowOpacity = 0
            o.host.frame = s.rect; o.host.masksToBounds = true; o.host.cornerRadius = SignArt.corner(s.rect, card); o.host.backgroundColor = CGColor(gray: 0.07, alpha: 1)
            o.host.contentsGravity = .resize; o.host.magnificationFilter = s.look.cover == .blur ? .linear : .nearest
            // 아직 읽지 못했으면 검게 덮어 둔다. 읽는 동안에도 아래가 보이면 안 된다.
            if s.look.cover == .solid { o.host.contents = nil }
            else if let frame { if fresh || was?.part != s.part || was?.look.cover != s.look.cover { o.host.contents = Blocks.read(frame, s.part, SignArt.grid(s.part, model.size), soft: s.look.cover == .blur, turn: model.deck.item?.videoComposition == nil ? model.main.video.preferredTransform : .identity) } }
            else { o.host.contents = nil }
            return
        }
        o.host.masksToBounds = false; o.host.cornerRadius = 0; o.host.backgroundColor = nil; o.host.contents = nil
        o.host.frame = CGRect(origin: .zero, size: card)
        guard let k = SignArt.ink(s, card) else { o.rim.isHidden = true; o.core.isHidden = true; return }
        let d = SignArt.shade(card)
        o.host.shadowOpacity = Float(d.alpha); o.host.shadowRadius = d.blur / 2; o.host.shadowOffset = CGSize(width: 0, height: d.down)
        for l in [o.rim, o.core] { l.isHidden = false; l.frame = o.host.bounds; l.path = k.path }
        o.rim.strokeColor = SignArt.rim(s.look.ink); o.rim.lineWidth = k.rim
        o.core.strokeColor = SignArt.color(s.look.ink); o.core.lineWidth = k.line; o.core.fillColor = k.fills ? SignArt.color(s.look.ink) : nil
    }
    private func edge(_ s: SignSight?) {
        // 선과 점은 종류마다 나오는 것이 다르다. 놓으면 무엇이 나와 있었든 통째로 거둔다.
        knobs.isHidden = s == nil
        guard let s else { return }
        // 상자와 화살표는 제 선이 곧 테두리다.
        line.isHidden = s.kind.inked; line.path = s.look.round && s.kind == .spot ? CGPath(ellipseIn: s.rect, transform: nil) : CGPath(rect: s.rect, transform: nil)
        let k = Self.knobs(s)
        for (i, d) in dots.enumerated() { d.isHidden = i >= k.count; if i < k.count { d.position = k[i] } }
    }
    /// 가림막이 보일 때만 재생기에서 장면을 받는다.
    private func look(_ model: MovieModel, _ u: Double, _ live: Bool) {
        guard sights.contains(where: { $0.kind == .veil && $0.look.cover != .solid }), let now = model.deck.item else {
            if let output, let item { item.remove(output) }
            output = nil; item = nil; frame = nil; return
        }
        if item !== now {
            if let output, let item { item.remove(output) }
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            now.add(o); output = o; item = now; asked = 0
        }
        guard let output, now.status == .readyToPlay else { return }
        let at = CMTime(seconds: u, preferredTimescale: 600_000)
        if output.hasNewPixelBuffer(forItemTime: at) || frame == nil, let b = output.copyPixelBuffer(forItemTime: at, itemTimeForDisplay: nil) { frame = b; reads += 1 }
        // 멈춘 채로 처음 붙이면 재생기가 장면을 다시 주지 않는다. 그 자리로 한 번 더 옮겨 받는다.
        else if frame == nil, !live, !model.playing, !model.seeking, Moment.now - asked > 0.4 { asked = Moment.now; model.deck.cue(u) }
    }
}
