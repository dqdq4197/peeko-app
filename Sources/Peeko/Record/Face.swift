import AVFoundation
import CoreGraphics

/// 화면 구석에 보이는 내 모습. 크기는 화면 짧은 변에 대한 비율이라 화질을 바꾸거나 배경에 올려도 같은 모양이다.
struct FaceLook: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable {
        case circle, square, wide
        var title: String { switch self { case .circle: L("동그라미"); case .square: L("네모"); case .wide: L("넓게") } }
        /// 높이에 대한 너비.
        var aspect: CGFloat { self == .wide ? 1.6 : 1 }
        func radius(_ s: CGSize) -> CGFloat { self == .circle ? s.height / 2 : min(s.width, s.height) * 0.2 }
    }
    enum Corner: String, Codable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var title: String { switch self { case .topLeft: L("왼쪽 위"); case .topRight: L("오른쪽 위"); case .bottomLeft: L("왼쪽 아래"); case .bottomRight: L("오른쪽 아래") } }
        var right: Bool { self == .topRight || self == .bottomRight }
        var bottom: Bool { self == .bottomLeft || self == .bottomRight }
        static func at(right: Bool, bottom: Bool) -> Corner { bottom ? (right ? .bottomRight : .bottomLeft) : right ? .topRight : .topLeft }
    }
    static let sizes: ClosedRange<Double> = 0.14...0.6, gap: CGFloat = 0.045
    var shown = true
    var shape = Shape.circle, corner = Corner.bottomRight
    /// 높이.
    var size = 0.28
    /// 흰 테두리의 굵기. 0에서 1. 그림자만으로도 구분되고, 흰 화면에서는 보이지 않으므로 처음에는 없다.
    var border = 0.0
    /// 화면이 다가가 있는 동안 작아져 내용을 덜 가린다.
    var shrinks = true
    var flipped = false

    func checked() -> FaceLook? {
        guard size.isFinite, border.isFinite else { return nil }
        var l = self
        l.size = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size)); l.border = min(1, max(0, border))
        return l
    }
    /// 구석에 놓이는 자리(왼쪽 위 기준). scale로 줄여도 구석에 붙어 있다.
    func frame(_ card: CGSize, scale: CGFloat = 1) -> CGRect {
        let short = min(card.width, card.height), gap = short * Self.gap
        var h = short * size * scale, w = h * shape.aspect
        let k = min(1, (card.width - gap * 2) / w); h *= k; w *= k
        return CGRect(x: corner.right ? card.width - gap - w : gap, y: corner.bottom ? card.height - gap - h : gap, width: w, height: h)
    }
    /// 손잡이를 끈 만큼 바뀐 크기. 구석은 그대로 두고 안쪽으로 끌면 커진다. 동그라미의 손잡이는 둘레의 비스듬한 곳에 있다.
    func sized(_ from: Double, _ dx: CGFloat, _ dy: CGFloat, in card: CGSize) -> Double {
        let inward = (dx * (corner.right ? -1 : 1) + dy * (corner.bottom ? 1 : -1)) / (1 + shape.aspect), reach: CGFloat = shape == .circle ? 0.854 : 0.94
        return min(Self.sizes.upperBound, max(Self.sizes.lowerBound, from + inward / reach / max(1, min(card.width, card.height))))
    }
    func line(_ card: CGSize) -> CGFloat { min(card.width, card.height) * 0.012 * border }
}

/// 내 모습을 화면 가득 보여 주거나 숨기는 구간. 때는 원본의 때.
struct FaceSpan: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case big, hidden; var title: String { self == .big ? L("크게") : L("숨기기") }; var name: String { self == .big ? L("크게") : L("숨김") }; var symbol: String { self == .big ? "person.fill" : "eye.slash.fill" } }
    static let shortest = 0.6
    var id = UUID()
    var start: Double, end: Double, kind = Kind.big
    var length: Double { end - start }
}

/// 편집한 내 모습. 녹화한 그대로면 저장하지 않는다.
struct FaceWork: Codable, Equatable {
    var look = FaceLook(), spans: [FaceSpan] = []
    func checked(_ duration: Double) -> FaceWork? {
        guard let l = look.checked() else { return nil }
        var out: [FaceSpan] = []
        for s in spans.sorted(by: { $0.start < $1.start }) where s.start >= 0 && s.end <= duration + 0.01 && s.length > 0 && s.start >= (out.last?.end ?? 0) - 1e-6 { out.append(s) }
        return FaceWork(look: l, spans: out)
    }
}

/// 어느 때에 얼굴이 어디에 어떤 모양으로 있는지. 미리보기와 저장이 함께 쓴다. 때는 이은 때.
struct FaceShow: Sendable, Equatable {
    struct Pose: Equatable {
        /// 화면의 왼쪽 위에서 잰 자리.
        var rect: CGRect, radius: CGFloat, line: CGFloat, alpha: CGFloat, shade: CGFloat
        func toward(_ t: Pose, _ k: CGFloat) -> Pose {
            func m(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            return Pose(rect: CGRect(x: m(rect.minX, t.rect.minX), y: m(rect.minY, t.rect.minY), width: m(rect.width, t.rect.width), height: m(rect.height, t.rect.height)),
                        radius: m(radius, t.radius), line: m(line, t.line), alpha: m(alpha, t.alpha), shade: m(shade, t.shade))
        }
        func near(_ t: Pose) -> Bool { abs(rect.minX - t.rect.minX) < 0.3 && abs(rect.minY - t.rect.minY) < 0.3 && abs(rect.width - t.rect.width) < 0.3 && abs(rect.height - t.rect.height) < 0.3 && abs(radius - t.radius) < 0.3 && abs(line - t.line) < 0.1 && abs(alpha - t.alpha) < 0.01 && abs(shade - t.shade) < 0.01 }
    }
    static let turn = 0.55
    let look: FaceLook, spans: [FaceSpan], from: Double, to: Double
    /// 이어 붙인 영상이라 찍은 얼굴이 없는 동안.
    var away: [ClosedRange<Double>] = []

    /// 얼마나 커졌고 얼마나 숨었는지. 영상의 처음과 끝에 닿은 구간은 움직임 없이 그 모습으로 시작하고 끝난다.
    /// 두 구간이 맞닿아 있으면 사이에 구석으로 돌아오지 않고 바로 이어진다.
    func amounts(_ t: Double) -> (big: Double, hidden: Double) {
        var big = 0.0, hidden = 0.0
        for (i, s) in spans.enumerated() {
            let time = min(Self.turn, s.length * 0.4)
            let before = i > 0 && s.start - spans[i - 1].end < 0.05 ? spans[i - 1] : nil, after = i + 1 < spans.count && spans[i + 1].start - s.end < 0.05 ? spans[i + 1] : nil
            var a = s.start, b = s.end
            var up = s.start <= from + 0.05, down = s.end >= to - 0.05
            if s.kind == .big {
                // 숨은 뒤나 숨기 전에는 가려지는 동안에도 큰 모습 그대로 둔다.
                if let o = before { up = true; if o.kind == .hidden { a = o.end - min(Self.turn, o.length * 0.4) } }
                if let o = after { down = true; if o.kind == .hidden { b = o.start + min(Self.turn, o.length * 0.4) } }
            } else { if before?.kind == .hidden { up = true }; if after?.kind == .hidden { down = true } }
            guard t >= a, t <= b else { continue }
            let k = min(up ? 1 : Zoom.ease((t - s.start) / time), down ? 1 : Zoom.ease((s.end - t) / time))
            if s.kind == .big { big = max(big, k) } else { hidden = max(hidden, k) }
        }
        return (big, hidden)
    }
    /// view는 화면에서 보이는 곳(줌).
    func pose(_ t: Double, view: CGRect, card: CGSize) -> Pose? {
        guard look.shown, card.width > 0, card.height > 0, !away.contains(where: { t >= $0.lowerBound - 1e-6 && t < $0.upperBound - 1e-6 }) else { return nil }
        let (b, hidden) = amounts(t), big = CGFloat(b), hide = CGFloat(hidden)
        guard hide < 1 else { return nil }
        let small = look.frame(card, scale: look.shrinks ? pow(max(0.05, view.width, view.height), 0.6) : 1)
        let rest = Pose(rect: small, radius: look.shape.radius(small.size), line: look.line(card), alpha: 1, shade: 1)
        var p = rest.toward(Pose(rect: CGRect(origin: .zero, size: card), radius: 0, line: 0, alpha: 1, shade: 0), big)
        let s = 0.14 * hide * (1 - big)
        p.rect = p.rect.insetBy(dx: p.rect.width * s / 2, dy: p.rect.height * s / 2); p.radius *= 1 - s
        p.alpha = 1 - hide
        return p
    }
}

/// 화면과 따로 녹화한 얼굴 영상. 원본 폴더에 함께 있다.
struct FaceRaw: @unchecked Sendable {
    let url: URL, asset: AVURLAsset, video: AVAssetTrack, look: FaceLook, poster: CGImage?
    static func load(_ r: RawStore.Raw) async -> FaceRaw? {
        guard FileManager.default.fileExists(atPath: r.face.path) else { return nil }
        let asset = AVURLAsset(url: r.face)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first, let range = try? await video.load(.timeRange), (try? await video.load(.preferredTransform)) != nil else { return nil }
        let look = (try? Data(contentsOf: r.faceLook)).flatMap { try? PropertyListDecoder().decode(FaceLook.self, from: $0) }?.checked() ?? FaceLook()
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 320, height: 320)
        let poster = try? await g.image(at: range.start + CMTimeMultiplyByFloat64(range.duration, multiplier: 0.5)).image
        return FaceRaw(url: r.face, asset: asset, video: video, look: look, poster: poster)
    }
}

extension RawStore.Raw {
    var face: URL { folder.appendingPathComponent("face.mov") }
    /// 녹화할 때의 자리와 모양. 편집은 여기에서 시작한다.
    var faceLook: URL { folder.appendingPathComponent("face.plist") }
}

extension MovieModel {
    var faceBase: FaceWork { FaceWork(look: raw?.face?.look ?? FaceLook()) }
    /// 화면과 포인터, 얼굴을 따로 얹어 다시 만들어야 하는지. 찍힌 얼굴은 줌을 따라 함께 커지므로 줌을 쓸 때도 다시 얹는다.
    var remakes: Bool { raw != nil && (look != nil || raw?.face != nil && (face != faceBase || !activeZooms.isEmpty)) }
    var faceShow: FaceShow? {
        guard raw?.face != nil else { return nil }
        let t = trim
        return FaceShow(look: face.look, spans: joinedSpans, from: t.start, to: t.end, away: away)
    }
    var faceFilm: FaceFilm? { remakes ? raw?.face.flatMap { f in faceShow.map { FaceFilm(url: f.url, show: $0, plan: reel.plan, seconds: duration, bits: stock.isPlain ? nil : ownBits) } } : nil }
    /// 화면 속 얼굴을 끌어 옮기거나 크기를 바꿀 수 있는지. 크게 보이거나 숨은 동안에는 잡지 않는다.
    var canSeat: Bool {
        guard side == .face, face.look.shown, !playing, progress == nil, let show = faceShow, !show.away.contains(where: { $0.contains(reel.joined(time)) }) else { return false }
        let a = show.amounts(reel.joined(time))
        return a.big == 0 && a.hidden == 0
    }
    var joinedSpans: [FaceSpan] { face.spans.map(joined).filter { $0.length >= 0.3 } }
    func joined(_ s: FaceSpan) -> FaceSpan { var s = s; s.start = reel.joined(s.start); s.end = reel.joined(s.end); return s }

    /// 막대를 끄는 동안의 변화는 한 번의 취소로 되돌린다.
    func changeFace(_ change: (inout FaceLook) -> Void) {
        guard progress == nil, raw?.face != nil else { return }
        var l = face.look
        change(&l)
        guard let l = l.checked(), l != face.look else { return }
        if before != nil { face.look = l }
        else if let t = faceTouch, Moment.date.timeIntervalSince(t) < 0.8, !done.isEmpty { face.look = l; undone = []; keep() }
        else { edit { face.look = l } }
        faceTouch = Moment.date; stageTouch = nil; lookTouch = nil
        renew()
    }

    // MARK: 구간

    var pickedPart: FaceSpan? { face.spans.first { $0.id == pickedSpan } }
    func spanGap(at t: Double) -> ClosedRange<Double>? { face.spans.map { s in let j = joined(s); return Zoom(start: j.start, end: j.end, stops: [.init(t: j.start, x: 0, y: 0)]) }.gap(at: reel.joined(t), duration: reel.total) }
    func addSpan(at t: Double, _ kind: FaceSpan.Kind = .big) {
        guard progress == nil, let g = spanGap(at: t) else { return }
        stopPlaying()
        let from = reel.source(g.lowerBound), s = FaceSpan(start: from, end: max(from + 1e-7, reel.source(g.upperBound, before: true)), kind: kind)
        edit { face.spans = (face.spans + [s]).sorted { $0.start < $1.start } }
        pickSpan(s.id)
    }
    /// 고른 구간이 보이게 재생 위치도 그 안으로 옮긴다.
    func pickSpan(_ id: UUID?) {
        pickedSpan = id
        guard let s = pickedPart else { return }
        let j = joined(s), u = reel.joined(time), time = min(FaceShow.turn, j.length * 0.4), a = j.start + time, b = max(a, j.end - time)
        guard u < a || u > b else { return }
        stopPlaying(); seek(reel.source(min(b, max(a, u))))
    }
    func setSpan(_ kind: FaceSpan.Kind) { guard progress == nil, let i = face.spans.firstIndex(where: { $0.id == pickedSpan }) else { return }; edit { face.spans[i].kind = kind } }
    func removeSpan() { guard progress == nil, let p = pickedSpan else { return }; edit { face.spans.removeAll { $0.id == p } }; pickedSpan = nil }
    /// 이웃과 겹치지 않는 데까지만 바꾼다. d는 이은 때, from은 끌기 시작할 때의 구간.
    func drag(_ from: FaceSpan, _ part: Part, by d: Double) {
        guard let i = face.spans.firstIndex(where: { $0.id == from.id }) else { return }
        let lo = i > 0 ? reel.joined(face.spans[i - 1].end) : 0, hi = i + 1 < face.spans.count ? reel.joined(face.spans[i + 1].start) : reel.total, j = joined(from)
        var out = from
        switch part {
        case .whole: let k = min(hi - j.end, max(lo - j.start, d)); out.start = reel.source(j.start + k); out.end = reel.source(j.end + k, before: true)
        case .start: out.start = reel.source(min(j.end - FaceSpan.shortest, max(lo, j.start + d)))
        case .end: out.end = reel.source(max(j.start + FaceSpan.shortest, min(hi, j.end + d)), before: true)
        }
        out.kind = face.spans[i].kind; face.spans[i] = out
    }
}
