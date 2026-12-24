import AppKit

/// 녹화하는 동안 포인터가 지나간 자리와 모양. 자리는 녹화 영역의 왼쪽 위에서 잰 비율이고, 영역 밖이면 0...1을 벗어난다.
struct PointerTrack: Codable, Equatable {
    /// 포인터 그림. 크기와 짚는 점은 화면 포인트로 잰다.
    struct Shape: Codable, Equatable { var png: Data, width: Double, height: Double, hotX: Double, hotY: Double }
    struct Spot: Equatable { var t: Double, x: Double, y: Double, shape: Int }
    struct Press: Codable, Equatable { var t: Double, x: Double, y: Double, right = false, end: Double? = nil }

    /// 녹화 영역의 크기(포인트). 포인터를 얼마나 크게 그릴지 정한다.
    var width: Double, height: Double
    var shapes: [Shape] = [], spots: [Spot] = [], presses: [Press] = []
    /// 녹화할 때 고른 강조. 편집은 여기에서 시작한다.
    var look: PointerLook?

    /// 길게 녹화하면 수만 줄이 되므로 자리는 한 줄에 16바이트로 묶는다.
    private enum CodingKeys: String, CodingKey { case width, height, shapes, spots, presses, look }
    init(width: Double, height: Double) { self.width = width; self.height = height }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        width = try c.decode(Double.self, forKey: .width); height = try c.decode(Double.self, forKey: .height)
        shapes = try c.decode([Shape].self, forKey: .shapes); presses = try c.decode([Press].self, forKey: .presses)
        look = (try? c.decodeIfPresent(PointerLook.self, forKey: .look))?.checked()
        let raw = [UInt8](try c.decode(Data.self, forKey: .spots))
        func word(_ i: Int) -> UInt32 { UInt32(raw[i]) | UInt32(raw[i + 1]) << 8 | UInt32(raw[i + 2]) << 16 | UInt32(raw[i + 3]) << 24 }
        func real(_ i: Int) -> Double { Double(Float(bitPattern: word(i))) }
        guard raw.count % 16 == 0, width > 0, height > 0 else { throw CaptureError("포인터 기록이 손상되었습니다.") }
        var last = -Double.infinity
        for i in stride(from: 0, to: raw.count, by: 16) {
            let s = Spot(t: real(i), x: real(i + 4), y: real(i + 8), shape: Int(word(i + 12)))
            guard s.t.isFinite, s.x.isFinite, s.y.isFinite, s.t >= last, shapes.indices.contains(s.shape) else { throw CaptureError("포인터 기록이 손상되었습니다.") }
            last = s.t; spots.append(s)
        }
    }
    func encode(to e: Encoder) throws {
        var raw = Data(capacity: spots.count * 16)
        for s in spots {
            for w in [Float(s.t).bitPattern, Float(s.x).bitPattern, Float(s.y).bitPattern, UInt32(s.shape)] { withUnsafeBytes(of: w.littleEndian) { raw.append(contentsOf: $0) } }
        }
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(width, forKey: .width); try c.encode(height, forKey: .height)
        try c.encode(shapes, forKey: .shapes); try c.encode(presses, forKey: .presses); try c.encode(raw, forKey: .spots); try c.encodeIfPresent(look, forKey: .look)
    }

    mutating func add(_ s: Spot) {
        // 기록 순서가 뒤바뀌거나 멈춰 있던 동안 같은 자리가 쌓이지 않게 한다.
        if let l = spots.last, s.t < l.t || (s.x == l.x && s.y == l.y && s.shape == l.shape) { return }
        spots.append(s)
    }
    mutating func lift(at t: Double) { if let i = presses.indices.last, presses[i].end == nil { presses[i].end = max(t, presses[i].t) } }

    /// 그때까지의 마지막 자리. 처음보다 앞이면 0.
    func index(_ t: Double) -> Int {
        var a = 0, b = spots.count
        while b - a > 1 { let m = (a + b) / 2; if spots[m].t <= t { a = m } else { b = m } }
        return a
    }
    /// 그때 포인터가 있던 자리. 움직이던 중이면 앞뒤를 잇고, 멈춰 있던 동안은 그 자리에 둔다.
    func spot(_ t: Double) -> Spot? {
        guard let first = spots.first else { return nil }
        if t <= first.t { return first }
        let a = index(t), b = a + 1, l = spots[a]
        guard b < spots.count, spots[b].t - l.t < 0.1 else { return l }
        let n = spots[b], k = (t - l.t) / max(n.t - l.t, 1e-6)
        return Spot(t: t, x: l.x + (n.x - l.x) * k, y: l.y + (n.y - l.y) * k, shape: l.shape)
    }
}

/// 화면이 그려질 때마다 포인터의 자리를, 조금 드물게 모양을 읽는다.
@MainActor
final class PointerWatch: NSObject {
    private var link: CADisplayLink?, ticks = 0, last: CGPoint?, shape = 0, seen: [Data: Int] = [:]
    private let found: (PointerTrack.Shape) -> Void, moved: (CGPoint, Int, TimeInterval) -> Void
    /// 점검에서는 정해 둔 길을 따라가게 한다.
    var locate: () -> CGPoint = { NSEvent.mouseLocation }

    /// found는 처음 보는 모양이 나올 때 차례대로, moved는 자리나 모양이 바뀔 때 불린다.
    init(_ screen: NSScreen, found: @escaping (PointerTrack.Shape) -> Void, moved: @escaping (CGPoint, Int, TimeInterval) -> Void) {
        self.found = found; self.moved = moved
        super.init()
        let l = screen.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }
    /// 멈춰 둔 동안 포인터를 옮겼을 수 있으므로 다음에 자리를 다시 적는다.
    func again() { last = nil }
    func stop() { link?.invalidate(); link = nil }

    @objc private func tick() {
        let p = locate(), was = shape
        if ticks % 4 == 0 { look() }
        ticks += 1
        guard !seen.isEmpty, p != last || shape != was else { return }
        last = p
        moved(p, shape, CACurrentMediaTime())
    }
    private func look() {
        guard let c = NSCursor.currentSystem else { return }
        let reps = c.image.representations.compactMap { $0 as? NSBitmapImageRep }.sorted { $0.pixelsWide < $1.pixelsWide }
        guard let small = reps.first, let bytes = small.bitmapData, c.image.size.width > 0 else { return }
        var key = Data(bytes: bytes, count: small.bytesPerRow * small.pixelsHigh)
        withUnsafeBytes(of: (c.hotSpot.x, c.hotSpot.y)) { key.append(contentsOf: $0) }
        if let i = seen[key] { shape = i; return }
        // 직접 그림을 만드는 앱에서 모양이 끝없이 쌓이지 않게 한다.
        guard seen.count < 200, let png = reps.last?.representation(using: .png, properties: [:]) else { return }
        shape = seen.count; seen[key] = shape
        found(.init(png: png, width: c.image.size.width, height: c.image.size.height, hotX: c.hotSpot.x, hotY: c.hotSpot.y))
    }
}

/// 포인터 없이 찍은 화면과 포인터 기록. 녹화한 동영상에는 이름표만 달아 두고, 편집할 때 찾아 쓴다.
enum RawStore {
    static var folder: URL = Library.folder.deletingLastPathComponent().appendingPathComponent("originals", isDirectory: true)
    private static let tag = "io.github.dqdq4197.peeko.raw"

    struct Raw { let folder: URL; 
        /// 넓은 화면을 받아 둔 큰 파일. 줄인 것이 생기면 그것을 쓰고 이것은 지운다.
        var wide: URL { folder.appendingPathComponent("wide.mov") }
        /// 녹화하다 저장 공간이 줄어 작게 이어 받은 뒷부분. 줄일 때 하나로 잇는다.
        var tail: URL { folder.appendingPathComponent("tail.mov") }
        var small: URL { folder.appendingPathComponent("screen.mov") }
        var screen: URL { let fm = FileManager.default; return !fm.fileExists(atPath: small.path) && fm.fileExists(atPath: wide.path) ? wide : small }
        var pointer: URL { folder.appendingPathComponent("pointer.plist") }
    }

    static func make() throws -> Raw {
        let r = Raw(folder: folder.appendingPathComponent(UUID().uuidString, isDirectory: true))
        try FileManager.default.createDirectory(at: r.folder, withIntermediateDirectories: true)
        return r
    }
    /// 기록을 마저 쓰고 동영상에 이름표를 단다. 기록이 있어야 온전한 원본이다.
    static func seal(_ r: Raw, _ track: PointerTrack, to movie: URL) throws {
        let e = PropertyListEncoder(); e.outputFormat = .binary
        try e.encode(track).write(to: r.pointer, options: .atomic)
        let name = Data(r.folder.lastPathComponent.utf8)
        guard name.withUnsafeBytes({ setxattr(movie.path, tag, $0.baseAddress, name.count, 0, 0) }) == 0 else { throw CaptureError("원본을 이어 두지 못했습니다.") }
    }
    /// 이름표는 다른 곳에서 온 파일에도 있을 수 있으므로 우리가 만든 이름만 받는다.
    static func name(_ movie: URL) -> String? {
        var b = [UInt8](repeating: 0, count: 64)
        let n = getxattr(movie.path, tag, &b, b.count, 0, 0)
        guard n > 0 else { return nil }
        return UUID(uuidString: String(decoding: b.prefix(n), as: UTF8.self))?.uuidString
    }
    static func find(_ movie: URL) -> Raw? {
        guard let n = name(movie) else { return nil }
        let r = Raw(folder: folder.appendingPathComponent(n, isDirectory: true)), fm = FileManager.default
        return fm.fileExists(atPath: r.pointer.path) && fm.fileExists(atPath: r.screen.path) ? r : nil
    }
    static func track(_ r: Raw) -> PointerTrack? { (try? Data(contentsOf: r.pointer)).flatMap { try? PropertyListDecoder().decode(PointerTrack.self, from: $0) } }
    static func drop(_ r: Raw) { try? FileManager.default.removeItem(at: r.folder) }

    /// 보관함에 짝이 되는 동영상이 없는 원본을 지운다. 녹화 중이거나 방금 버린 것을 건드리지 않게 하루가 지난 것만 본다.
    static func tidy(_ media: URL = Library.folder, now: Date = Date()) {
        let fm = FileManager.default
        // 보관함을 읽지 못했으면 짝이 없는 것인지 알 수 없다.
        guard let movies = try? fm.contentsOfDirectory(at: media, includingPropertiesForKeys: nil),
              let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let used = Set(movies.filter { $0.pathExtension == "mov" }.compactMap(name))
        for d in all where UUID(uuidString: d.lastPathComponent) != nil && !used.contains(d.lastPathComponent) {
            guard let t = try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(t) > 86_400 else { continue }
            try? fm.removeItem(at: d)
        }
    }
}
