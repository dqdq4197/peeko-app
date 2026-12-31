import AppKit

/// 원본을 조금 돌려 수평을 맞춘다. 이미지의 크기는 그대로 두고, 빈 모서리가 보이지 않을 만큼만 키워 그 안에서 돌린다.
enum Tilt {
    static let most: CGFloat = 45
    /// s 크기를 deg도 돌리고도 가득 채우려면 키워야 하는 배율. 가장자리가 비치지 않게 1화소쯤 여유를 둔다.
    static func zoom(_ s: CGSize, _ deg: CGFloat) -> CGFloat {
        guard deg != 0, s.width > 0, s.height > 0 else { return 1 }
        let a = abs(deg) * .pi / 180
        return cos(a) + sin(a) * max(s.width / s.height, s.height / s.width) + 1.5 / min(s.width, s.height)
    }
    /// 돌리기 전의 좌표를 시계 방향으로 deg도 돌린 뒤의 좌표로.
    static func transform(_ s: CGSize, _ deg: CGFloat) -> CGAffineTransform {
        guard deg != 0 else { return .identity }
        let k = zoom(s, deg)
        return CGAffineTransform(translationX: -s.width / 2, y: -s.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: -deg * .pi / 180)).concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: s.width / 2, y: s.height / 2))
    }
    /// 틀의 가운데에 있던 것이 그대로 가운데에 오게 옮긴다. 크기는 지키고 이미지 밖으로는 나가지 않는다.
    static func follow(_ r: CGRect, _ t: CGAffineTransform, in paper: CGRect) -> CGRect {
        let c = CGPoint(x: r.midX, y: r.midY), to = c.applying(t)
        guard r != paper else { return r }
        return AreaMath.move(r, by: CGPoint(x: (to.x - c.x).rounded(), y: (to.y - c.y).rounded()), in: paper)
    }
    static func text(_ deg: CGFloat) -> String {
        let v = (deg * 10).rounded() / 10
        return (v < 0 ? "−" : "") + String(format: "%.1f°", abs(v))
    }
}

extension Mark {
    /// 원본이 기울어진 만큼 따라간 표시. 선은 함께 돌고, 상자와 글은 바로 선 채 짚던 곳을 따라간다.
    func leaned(_ t: CGAffineTransform, _ k: CGFloat, _ by: CGFloat, own: (CGPoint) -> Bool) -> Mark {
        var m = self
        if let patch, own(CGPoint(x: patch.rect.midX, y: patch.rect.midY)) {
            m.patch = Patch(rect: Self.carry(patch.rect, t, k), image: patch.image, tilt: patch.tilt + by)
        }
        guard tool != .image, own(tool == .pointer ? spot : erased ? start : CGPoint(x: body.midX, y: body.midY)) else { return m }
        switch tool {
        case .text where !erased, .counter:
            let from = CGPoint(x: body.midX, y: body.midY), to = from.applying(t), aim = tip.applying(t)
            m.start = CGPoint(x: start.x + to.x - from.x, y: start.y + to.y - from.y)
            if tail != .zero { m.tail = CGPoint(x: aim.x - m.start.x, y: aim.y - m.start.y) }
        case .pointer:
            let to = spot.applying(t)
            m.start = CGPoint(x: start.x + to.x - spot.x, y: start.y + to.y - spot.y); m.end = CGPoint(x: end.x + to.x - spot.x, y: end.y + to.y - spot.y)
        case .pixelate:   // 가린 것이 조금도 드러나지 않게 돌아간 자리를 모두 덮는다.
            m.place = rect.applying(t)
        case .rect, .ellipse, .spotlight, .highlight where !isStroke:
            m.place = Self.carry(rect, t, k)
            if !bands.isEmpty { m.points = bands.flatMap { let r = Self.carry($0, t, k); return [r.origin, CGPoint(x: r.maxX, y: r.maxY)] } }
        default:
            m.start = start.applying(t); m.end = end.applying(t)
            m.points = points.map { $0.applying(t) }
        }
        m.cropped = cropped
        return m
    }
    /// 가운데는 따라가고 모양은 바로 서 있는 상자.
    private static func carry(_ r: CGRect, _ t: CGAffineTransform, _ k: CGFloat) -> CGRect {
        let c = CGPoint(x: r.midX, y: r.midY).applying(t), w = r.width * k, h = r.height * k
        return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    }
}

extension Drawing {
    /// 기울기를 deg로 바꾼 그림. 표시와 자른 곳도 따라간다. 넣은 이미지와 그 위의 표시는 그대로 있다.
    func leaned(to deg: CGFloat, _ r: Renderer) -> Drawing {
        guard deg != tilt else { return self }
        let s = r.full(self).size, t = Tilt.transform(s, tilt).inverted().concatenating(Tilt.transform(s, deg)), k = Tilt.zoom(s, deg) / Tilt.zoom(s, tilt)
        let base = r.baseRect(self), over = marks.filter { $0.tool == .image }.map(\.rect)
        let own: (CGPoint) -> Bool = { p in base.insetBy(dx: -0.5, dy: -0.5).contains(p) && !over.contains { $0.contains(p) } }
        var d = self
        d.tilt = deg
        if let c = crop, own(CGPoint(x: c.midX, y: c.midY)) { d.crop = Tilt.follow(c, t, in: r.paper(self)) }
        d.marks = marks.map { $0.leaned(t, k, deg - tilt, own: own) }
        return d.tucked(from: self, r)
    }
}

extension Renderer {
    /// 원본을 그린다. 기운 만큼은 그릴 때 돌려 화질이 한 번만 바뀐다.
    func paintBase(_ image: CGImage, _ d: Drawing, in ctx: CGContext) {
        let full = full(d)
        guard d.tilt != 0 else { ctx.draw(image, in: full); return }
        ctx.clip(to: full)
        let turn = Tilt.transform(full.size, d.tilt)
        if leaning, !exporting, let space = ctx.colorSpace ?? screenSpace, space.model == .rgb, Self.drawTogether(image, full, turn, space, in: ctx) { shared += 1; return }
        ctx.concatenate(turn)
        // 돌려 그릴 때는 낮은 품질이 오히려 느리다.
        if ctx.interpolationQuality != .none { ctx.interpolationQuality = .high }
        ctx.draw(image, in: full)
    }
    /// 여러 코어가 가로 띠를 하나씩 맡아 돌려 그린다. macOS는 이미지 한 장을 코어 하나로만 그려서, 큰 화면에서는 손을 따라가기 빠듯하다.
    /// 띠마다 같은 방법으로 같은 자리에 그리므로 한 번에 그린 것과 그림이 같다. 작거나 만들 수 없으면 false.
    static func drawTogether(_ image: CGImage, _ rect: CGRect, _ turn: CGAffineTransform, _ space: CGColorSpace, in ctx: CGContext) -> Bool {
        let m = ctx.ctm, box = ctx.boundingBoxOfClipPath.applying(m).integral
        guard !box.isNull, box.width * box.height >= 300_000, box.width <= 16384, box.height <= 16384 else { return false }
        let w = Int(box.width), h = Int(box.height), row = w * 4, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let bytes = calloc(h, row) else { return false }
        let parts = min(12, max(1, ProcessInfo.processInfo.activeProcessorCount)), whole = turn.concatenating(m)
        let drawn = UnsafeMutableBufferPointer<Bool>.allocate(capacity: parts)
        drawn.initialize(repeating: false)
        defer { drawn.deallocate() }
        DispatchQueue.concurrentPerform(iterations: parts) { i in
            let top = h * i / parts, end = h * (i + 1) / parts
            guard let c = CGContext(data: bytes + top * row, width: w, height: end - top, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: info) else { return }
            c.translateBy(x: -box.minX, y: -box.minY - CGFloat(h - end))
            c.concatenate(whole)
            c.interpolationQuality = .high
            c.draw(image, in: rect)
            drawn[i] = true
        }
        guard drawn.allSatisfy({ $0 }), let data = CGDataProvider(dataInfo: nil, data: bytes, size: h * row, releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }) else { free(bytes); return false }
        guard let made = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                                 provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return false }
        ctx.saveGState()
        ctx.concatenate(m.inverted())
        ctx.interpolationQuality = .none
        ctx.draw(made, in: box)
        ctx.restoreGState()
        return true
    }
    /// 고친 글자의 바탕을 덮는다.
    func paintPatch(_ p: Patch, _ tone: Tone, in ctx: CGContext) {
        ctx.saveGState()
        if p.tilt == 0 { ctx.interpolationQuality = .none } else {
            ctx.interpolationQuality = .high
            ctx.translateBy(x: p.rect.midX, y: p.rect.midY); ctx.rotate(by: -p.tilt * .pi / 180); ctx.translateBy(x: -p.rect.midX, y: -p.rect.midY)
        }
        ctx.draw(toned(p.image, tone.flat), in: p.rect)
        ctx.restoreGState()
    }
}

extension Editor {
    /// 다이얼을 잡고 놓을 때. 한 번 끄는 동안의 변화는 한 번에 취소된다.
    func leaning(_ on: Bool) {
        guard on != leans else { return }
        leanHeld = false; leans = on
        if !on { findText() }
    }
    /// 기울기를 정한다. step이면 앞의 조작과 묶지 않고 따로 취소된다.
    func setTilt(_ deg: CGFloat, step: Bool = false) {
        let deg = (min(Tilt.most, max(-Tilt.most, deg)) * 10).rounded() / 10
        guard deg != drawing.tilt, deg.isFinite else { return }
        // 여러 번 고쳐도 조금씩 어긋나지 않게, 다른 것을 바꾸기 전까지는 처음 모습에서 다시 셈한다.
        if leanSeed?.to != drawing { leanSeed = (drawing, drawing) }
        if let f = cropDraft, frameSeed?.to != f { frameSeed = (f, drawing.tilt, f) }
        if leans { if !leanHeld { checkpoint(); leanHeld = true } } else { touch(Self.tiltTouch, apart: step) }
        drawing = leanSeed!.from.leaned(to: deg, renderer)
        leanSeed!.to = drawing
        if cropDraft != nil, let s = frameSeed { frameSeed!.to = followed(s.from, from: s.tilt); cropDraft = frameSeed!.to }
        if !leans { findText() }
    }
    /// 기울기를 from에서 지금으로 바꾼 뒤 틀이 놓일 자리.
    func followed(_ frame: CGRect, from: CGFloat) -> CGRect {
        let s = renderer.full(drawing).size, c = CGPoint(x: frame.midX, y: frame.midY)
        guard renderer.baseRect(drawing).contains(c) else { return frame }
        return Tilt.follow(frame, Tilt.transform(s, from).inverted().concatenating(Tilt.transform(s, drawing.tilt)), in: paper)
    }
    /// 되돌려 기울기가 달라졌을 때 틀도 전에 있던 자리로.
    func followTilt(_ frame: CGRect, from: CGFloat) {
        if let s = frameSeed, s.to == frame, s.tilt == drawing.tilt { cropDraft = s.from } else { cropDraft = followed(frame, from: from) }
    }
    /// 지금 틀 안의 사진에서 기준이 될 선을 찾아 바로 세운다.
    func level() {
        guard !levels else { return }
        let base = renderer.baseRect(drawing), view = (cropDraft ?? base).intersection(base)
        guard !view.isNull, view.width >= 40, view.height >= 40 else { HUD.show(L("기준이 될 선을 찾지 못했습니다")); return }
        var d = drawing.untoned
        d.marks = []; d.cut = nil
        let k = min(1, 900 / max(view.width, view.height)), was = drawing.tilt
        guard let image = renderer.paperImage(d, view, Int(view.width * k), Int(view.height * k)) else { return }
        levels = true
        Task {
            let found = await Apart.run { Level.find(in: image) }
            levels = false
            guard tool == .crop, drawing.tilt == was else { return }   // 찾는 사이에 직접 고쳤으면 그쪽을 따른다.
            guard let found else { HUD.show(L("기준이 될 선을 찾지 못했습니다")); return }
            if abs(found) < 0.15 { HUD.show(L("이미 반듯합니다")) } else { setTilt(was - CGFloat(found), step: true) }
        }
    }
}
