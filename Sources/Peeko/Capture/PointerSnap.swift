import AppKit

/// 찍는 순간의 포인터. 화면은 포인터 없이 찍고, 나중에 옮기거나 지울 수 있게 표시로 따로 얹는다.
struct PointerSnap {
    /// 짚고 있던 곳(전체 화면 좌표).
    var at: CGPoint
    var image: CGImage
    /// 크기와 짚는 점(포인트). 짚는 점은 그림의 왼쪽 위에서 잰다.
    var size: CGSize, hot: CGPoint
    /// 찍은 이미지가 덮는 자리.
    private(set) var place = CGRect.null

    init(at: CGPoint, image: CGImage, size: CGSize, hot: CGPoint) { self.at = at; self.image = image; self.size = size; self.hot = hot }

    /// 설정에서 켰을 때만 지금의 포인터를 기억한다. 글을 치느라 숨어 있으면 없다.
    @MainActor static func take() -> PointerSnap? { UserDefaults.standard.bool(forKey: Pref.capturePointer) ? now() : nil }
    @MainActor static func now() -> PointerSnap? {
        guard let c = NSCursor.currentSystem, c.image.size.width > 0, c.image.size.height > 0,
              let big = c.image.representations.compactMap({ ($0 as? NSBitmapImageRep)?.cgImage }).max(by: { $0.width < $1.width }) else { return nil }
        // macOS는 포인터를 왼쪽 위에서 센 정수 자리에 그린다.
        let p = NSEvent.mouseLocation
        return PointerSnap(at: CGPoint(x: p.x.rounded(.down), y: p.y.rounded(.up)), image: big, size: c.image.size, hot: c.hotSpot)
    }
    /// 화면 맨 위 줄의 자리는 화면의 위 끝과 같아서, 위 끝은 넣고 아래 끝은 뺀다.
    func covers(_ r: CGRect) -> Bool { at.x >= r.minX && at.x < r.maxX && at.y > r.minY && at.y <= r.maxY }
    /// 이 자리를 찍었을 때. 짚는 곳이 밖이면 담지 않는다.
    func over(_ r: CGRect) -> PointerSnap? {
        guard covers(r) else { return nil }
        var s = self
        s.place = r
        return s
    }
    /// 창을 찍었을 때. 앞에 있는 다른 창을 짚고 있었으면 담지 않는다. 꾸민 창은 둘레만큼 넓다.
    func over(window id: CGWindowID, in windows: [(id: CGWindowID, frame: CGRect)], pixels: CGSize, scale: CGFloat) -> PointerSnap? {
        guard let w = windows.first(where: { covers($0.frame) }), w.id == id else { return nil }
        let r = w.frame.insetBy(dx: -(pixels.width / scale - w.frame.width) / 2, dy: -(pixels.height / scale - w.frame.height) / 2)
        return over(r)
    }
    /// 찍은 이미지 위의 표시. pixels는 그 이미지의 크기.
    func mark(_ pixels: CGSize) -> Mark? {
        guard place.width > 0, place.height > 0 else { return nil }
        let k = pixels.width / place.width, box = CGSize(width: size.width * k, height: size.height * k)
        guard box.width >= 1, box.height >= 1 else { return nil }
        // 키워도 또렷하게 큰 그림을 담되, 네 배를 넘지 않는다.
        let fine = min(4, max(1, CGFloat(image.width) / box.width)), w = Int((box.width * fine).rounded()), h = Int((box.height * fine).rounded())
        guard let c = Renderer.bitmap(w, h) else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let made = c.makeImage() else { return nil }
        let tip = CGPoint(x: (at.x - place.minX) * k, y: (at.y - place.minY) * k)
        var m = Mark(tool: .pointer, start: .zero, end: CGPoint(x: box.width, y: box.height), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), width: 1)
        m.insert = Insert(image: made, scale: fine)
        m.hot = CGPoint(x: min(1, max(0, hot.x / size.width)), y: min(1, max(0, 1 - hot.y / size.height)))
        m.offset(tip.x - m.spot.x, tip.y - m.spot.y)
        return m
    }
}

extension Mark {
    static let pointerSizes: ClosedRange<CGFloat> = 0.5...6
    /// 포인터가 짚는 곳.
    var spot: CGPoint { CGPoint(x: rect.minX + rect.width * hot.x, y: rect.minY + rect.height * hot.y) }
    /// 찍을 때 보이던 크기의 몇 배인지.
    var pointerSize: CGFloat { insert.map { rect.width / (CGFloat($0.image.width) / $0.scale) } ?? 1 }
    /// 짚는 곳은 그대로 두고 크기만 바꾼다.
    mutating func resizePointer(_ k: CGFloat) {
        guard tool == .pointer, let i = insert else { return }
        let k = min(Self.pointerSizes.upperBound, max(Self.pointerSizes.lowerBound, k)), at = spot
        let w = CGFloat(i.image.width) / i.scale * k, h = CGFloat(i.image.height) / i.scale * k
        let was = cropped
        start = CGPoint(x: at.x - w * hot.x, y: at.y - h * hot.y); end = CGPoint(x: start.x + w, y: start.y + h)
        cropped = was
    }
    /// 짚는 곳에서 가장 먼 모서리. 여기를 끌면 크기가 바뀐다.
    var pointerGrip: CGPoint { let r = rect; return CGPoint(x: hot.x < 0.5 ? r.maxX : r.minX, y: hot.y < 0.5 ? r.maxY : r.minY) }
}

extension Library {
    /// 포인터를 얹은 PNG와, 포인터가 따로 있는 편집 정보를 함께 만든다. 카드와 공유에는 얹은 것이, 편집기에는 따로인 것이 쓰인다.
    static func write(_ image: CGImage, to url: URL, scale: CGFloat, framed: Bool = false, pointer: PointerSnap? = nil, side given: URL? = nil) throws {
        guard let mark = pointer?.mark(CGSize(width: image.width, height: image.height)), let side = given ?? Project.sidecar(for: url), let flat = stamped(image, mark) else {
            return try writePNG(image, to: url, scale: scale, framed: framed)
        }
        var clean: Data?, failed: Error?
        // 두 장을 함께 만들어, 기다리는 시간이 한 장일 때와 비슷하게 한다.
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            if i == 0 { clean = Project.png(image) } else { do { try writePNG(flat, to: url, scale: scale, framed: framed) } catch { failed = error } }
        }
        if let failed { throw failed }
        // 편집 정보를 못 남겨도 찍은 것은 잃지 않는다.
        do {
            guard let clean else { throw CaptureError("원본 이미지를 담지 못했습니다.") }
            try Project(scale: scale, png: clean, drawing: Drawing(marks: [mark]), untouched: true).write(to: side)
        } catch { NSLog("포인터를 따로 남기지 못했습니다: %@", error.localizedDescription) }
    }
    /// 이미지의 색을 바꾸지 않고 그 위에 표시만 그린다.
    static func stamped(_ image: CGImage, _ mark: Mark) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        c.interpolationQuality = .high
        Renderer.paint(mark, in: c)
        return c.makeImage()
    }
}
