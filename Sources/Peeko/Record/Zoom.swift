import CoreImage
import CoreVideo
import Foundation

/// 녹화하면서 누른 때와 자리. 자리는 화면의 왼쪽 위에서 잰 비율(0~1)이다.
struct ClickSpot: Codable, Equatable { var t: Double, x: Double, y: Double }

/// 화면이 다가갔다 돌아오는 한 구간.
struct Zoom: Codable, Equatable, Identifiable {
    /// 이때까지 이 자리를 가운데로 보여 준다.
    struct Stop: Codable, Equatable {
        var t: Double, x: Double, y: Double
        /// 화면이 이 자리로 떠나고 도착하는 때. 포인터의 움직임에서 그때그때 구하며 파일에는 적지 않는다.
        var way: ClosedRange<Double>? = nil
        private enum CodingKeys: String, CodingKey { case t, x, y }
    }
    static let shortest = 0.6, scales: ClosedRange<Double> = 1.2...4
    var id = UUID()
    var start: Double, end: Double, scale = 2.0
    /// 하나 이상. 때 순서대로 둔다.
    var stops: [Stop]
    var length: Double { end - start }
    /// 다가가고 돌아오는 데 걸리는 시간. 짧은 구간에서는 줄인다.
    var rise: Double { min(0.75, length * 0.4) }
    var fall: Double { min(0.85, length * 0.4) }
    /// 다가가는 때.
    var approach: ClosedRange<Double> { stops[0].way.flatMap { $0.lowerBound >= start - 1e-6 && $0.upperBound <= end - fall ? $0 : nil } ?? start...(start + rise) }
    /// 다 다가가 있는 때.
    var held: ClosedRange<Double> { approach.upperBound...max(approach.upperBound, end - fall) }

    static func ease(_ x: Double) -> Double { let k = min(1, max(0, x)); return k * k * k * (k * (k * 6 - 15) + 10) }

    /// t에 가운데로 둘 자리. 다음 자리로는 그때에 맞춰 도착하도록 미리 떠난다.
    func center(_ t: Double) -> CGPoint {
        var p = CGPoint(x: stops[0].x, y: stops[0].y)
        for (a, b) in zip(stops, stops.dropFirst()) {
            let time = min(0.7, max(0.15, (b.t - a.t) * 0.85)), way = b.way ?? (b.t - time)...b.t
            let k = Self.ease((t - way.lowerBound) / max(way.upperBound - way.lowerBound, 0.01))
            if k <= 0 { break }
            p.x += (b.x - p.x) * k; p.y += (b.y - p.y) * k
        }
        return p
    }
    /// 얼마나 다가가 있는지(0~1).
    func nearness(_ t: Double) -> Double {
        let near = approach
        return min(Self.ease((t - near.lowerBound) / max(near.upperBound - near.lowerBound, 0.01)), Self.ease((end - t) / fall))
    }
    /// t에 보일 곳(0~1, 왼쪽 위 기준).
    func view(_ t: Double) -> CGRect {
        let k = nearness(t)
        guard k > 0, scale > 1 else { return .unit }
        // 배율은 곱으로 늘려야 다가가는 빠르기가 고르게 느껴진다. 화면 가장자리 밖은 보이지 않게 한다.
        let s = pow(scale, k), c = center(t)
        func edge(_ c: Double) -> Double { min(1, max(0, (c * scale - 0.5) / (scale - 1))) * (1 - 1 / s) }
        return CGRect(x: edge(c.x), y: edge(c.y), width: 1 / s, height: 1 / s)
    }
    /// 지금 보이는 자리의 정거장.
    func stop(at t: Double) -> Int { stops.lastIndex { ($0.way?.upperBound ?? $0.t) <= t + 0.01 } ?? 0 }
    mutating func shift(_ d: Double) { start += d; end += d; for i in stops.indices { stops[i].t += d } }

    /// 클릭으로 만든 자리는, 보이는 포인터가 그곳으로 떠나고 도착하는 때에 맞춰 화면도 옮긴다.
    /// 클릭한 때만 보고 움직이면 포인터가 먼저 가서 기다릴 때 화면 밖으로 나간다. 직접 옮긴 자리는 그대로 둔다.
    func paced(_ clicks: [ClickSpot], _ path: (Double) -> CGPoint?) -> Zoom {
        var z = self
        for i in stops.indices {
            let s = stops[i], lead = i == 0 ? 0 : Self.lead
            guard let c = clicks.first(where: { abs($0.t - lead - s.t) < 0.005 }), i > 0 || abs(s.t - start - 1) < 0.05 else { continue }
            let from = i == 0 ? start : max(stops[i - 1].t + (i == 1 ? 0.02 : Self.lead + 0.02), z.stops[i - 1].way?.upperBound ?? 0)
            guard c.t - from > 0.2, let goal = path(c.t), let home = path(from) else { continue }
            func far(_ p: CGPoint) -> Double { hypot(p.x - goal.x, p.y - goal.y) }
            // 가까이에서 움직였으면 맞출 것이 없다.
            let all = far(home)
            guard all * scale > 0.15 else { continue }
            var t = c.t, late: Double?, early = from
            while t > from {
                t -= 1.0 / 60
                guard let p = path(t) else { break }
                if late == nil { if far(p) > all * 0.1 { late = t } } else if far(p) > all * 0.9 { early = max(from, t); break }
            }
            guard let late else { continue }
            // 처음과 끝이 느린 움직임이므로 길의 10%에서 90%까지가 가운데 절반이 되게 잡는다.
            let mid = (early + late) / 2
            var time = min(1.2, max(i == 0 ? rise : 0.45, (late - early) * 2))
            // 누르자마자 떠났으면 앞이 모자란 만큼 뒤도 줄여, 길의 가운데를 함께 지나게 한다.
            if i > 0 { time = max(0.45, min(time, (mid - from) * 2)) }
            let end = i == 0 ? min(c.t, max(start + rise, mid + time / 2)) : min(c.t, max(from + 0.15, mid + time / 2))
            z.stops[i].way = max(from, end - time)...end
        }
        return z
    }
    /// 이어진 클릭에서는 누르기 조금 전에 도착한다.
    static let lead = 0.12
    /// 클릭에서 줌을 만든다. 누르기 전에 다가가 있고, 가까이 이어지는 클릭은 나갔다 오지 않고 옆으로 옮겨 간다.
    static func auto(_ clicks: [ClickSpot], duration: Double) -> [Zoom] {
        var out: [Zoom] = []
        for c in clicks.sorted(by: { $0.t < $1.t }) where c.t >= 0 && c.t <= duration {
            let from = max(0, c.t - 1), to = min(duration, c.t + 2.1)
            if var z = out.last, from < z.end + 0.9 {
                z.end = max(z.end, to)
                // 이미 잘 보이는 곳을 누르면 화면을 흔들지 않는다.
                let last = z.stops.last!, near = 0.32 / z.scale
                func seen(_ v: Double, _ c: Double) -> Bool { abs(v - min(1 - 0.5 / z.scale, max(0.5 / z.scale, c))) <= near }
                if !(seen(c.x, last.x) && seen(c.y, last.y)) { z.stops.append(Stop(t: c.t - lead, x: c.x, y: c.y)) }
                out[out.count - 1] = z
            } else if to - from >= shortest { out.append(Zoom(start: from, end: to, stops: [Stop(t: c.t, x: c.x, y: c.y)])) }
        }
        return out
    }
}

extension CGRect {
    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// 남긴 곳 안에서 누른 것인지.
    func holds(_ c: ClickSpot) -> Bool { self == .unit || c.x >= minX && c.x <= maxX && c.y >= minY && c.y <= maxY }
    /// v가 이 안에서 차지하는 자리(0~1).
    func part(_ v: CGRect) -> CGRect { self == .unit ? v : CGRect(x: (v.minX - minX) / width, y: (v.minY - minY) / height, width: v.width / width, height: v.height / height) }
}

extension [Zoom] {
    func view(_ t: Double) -> CGRect { first { t >= $0.start && t <= $0.end }?.view(t) ?? .unit }
    /// t에 새 줌을 넣을 수 있는 빈 자리. 좁으면 nil.
    func gap(at t: Double, duration: Double, length: Double = 2.4) -> ClosedRange<Double>? {
        guard !contains(where: { t >= $0.start && t <= $0.end }) else { return nil }
        let lo = map(\.end).filter { $0 <= t }.max() ?? 0, hi = map(\.start).filter { $0 >= t }.min() ?? duration
        guard hi - lo >= Zoom.shortest else { return nil }
        let n = Swift.min(length, hi - lo), a = Swift.min(hi - n, Swift.max(lo, t - n / 2))
        return a...(a + n)
    }
}

/// 동영상의 편집 정보. 이름을 바꾸거나 복사해도 따라가고, 동영상 파일은 건드리지 않는다.
enum MovieNote {
    struct Work: Codable, Equatable { var on = false, zooms: [Zoom] = [], clips: [Clip]?, stage: Stage?, pointer: PointerLook?, sound: [Double]?, tunes: [Tune]?, effects: [Effect]?, effectLevel: Double?, face: FaceWork?, pan: PanWork?, notes: [Note]?, captions: [Caption]?, captionLook: CaptionLook?, says: [Say]?, sayLevel: Double?, raw: Bool?, crop: CGRect?, stock: [Splice]?, signs: [Sign]?, secrets: Secrets? }

    static func clicks(_ url: URL) -> [ClickSpot] { read(url, \.clicks) ?? [] }
    static func setClicks(_ v: [ClickSpot], _ url: URL) { if !v.isEmpty { write(url, \.clicks, v) } }
    /// 손상된 값은 쓰지 않는다.
    /// film이면 완성본을 저장할 때의 편집이다. duration은 원본의 길이.
    static func work(_ url: URL, film: Bool = false, duration: Double) -> Work? {
        flush()
        guard var w: Work = read(url, film ? \.current : \.work) else { return nil }
        if let s = w.stock, !Stock.sound(s, duration) { w.stock = nil }
        // 이어 붙인 것까지 넣은 길이로 살핀다.
        let duration = Stock.length(w.stock, duration)
        w.zooms = w.zooms.filter { !$0.stops.isEmpty && $0.start >= 0 && $0.end <= duration + 0.01 && $0.length > 0 && $0.scale > 1 && $0.scale <= 10 }.sorted { $0.start < $1.start }
        w.stage = w.stage?.checked()
        if let s = w.stage, s.backdrop == nil, s.fills == nil { w.stage?.ratio = nil }
        w.pointer = w.pointer?.checked()
        w.face = w.face?.checked(duration)
        w.pan = w.pan?.checked(duration)
        w.crop = w.crop.flatMap(MovieModel.checked)
        w.notes = w.notes.map { Note.checked($0, duration) }
        w.signs = w.signs.map { Sign.checked($0, duration) }
        w.secrets = w.secrets?.checked(duration)
        w.captions = w.captions?.compactMap { $0.checked(duration) }; w.captionLook = w.captionLook?.checked
        w.tunes = w.tunes?.compactMap { $0.checked() }
        w.says = w.says?.compactMap { $0.checked(duration) }
        if let v = w.sayLevel, !v.isFinite || !Loudness.range.contains(v) { w.sayLevel = nil }
        w.effects = w.effects?.compactMap { $0.checked(duration) }
        if let v = w.effectLevel, !v.isFinite || !Loudness.range.contains(v) { w.effectLevel = nil }
        // 배경 사진이 없는 다른 컴퓨터에서는 영상의 색으로 대신한다.
        // 다른 Mac에서 온 배경 사진은 편집 정보와 함께 있다.
        if let name = w.stage?.picture, PictureStore.data(name) == nil, let d = Ties.find(url).flatMap({ try? Data(contentsOf: $0.picture) }) { _ = PictureStore.embed(d, as: name) }
        if let s = w.stage, s.backdrop == Stage.picked, s.picture.flatMap(PictureStore.data) == nil { w.stage?.backdrop = Stage.autoColor; w.stage?.picture = nil }
        return w
    }
    /// 이 영상이 쓰는 음악과 효과음 파일들.
    static func songs(_ url: URL) -> [String] { flush(); return Ties.find(url).map(songs) ?? [] }
    /// 이 파일에 적힌 편집들. 완성본은 저장할 때의 것과 고치고 있는 것도 있다.
    private static func works(_ t: Tie) -> [Work] { [t.work, t.made, t.next].compactMap(written) }
    static func written(_ f: URL) -> Work? { (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode(Work.self, from: $0) } }
    /// 편집 하나가 쓰는 이어 붙인 영상과 소리. 보낼 파일에는 보내는 편집의 것만 담는다.
    static func joined(_ w: Work) -> [String] { w.stock?.compactMap(\.file) ?? [] }
    static func songs(_ w: Work) -> [String] {
        var out = w.tunes?.map(\.file) ?? []; out += w.effects?.map(\.file) ?? []
        for s in w.says ?? [] { out.append(s.file); if let c = s.clean { out.append(c) } }
        return out
    }
    /// 적힌 편집 가운데 어느 하나라도 쓰는 것. 정리할 때 남길 것을 고른다.
    static func joined(_ t: Tie) -> [String] { works(t).flatMap { joined($0) } }
    static func songs(_ t: Tie) -> [String] { works(t).flatMap { songs($0) } }
    /// 고칠 때마다 부른다. 긴 영상은 적을 것이 몇 MB여서 뒤에서 적고, 잇따라 고치면 마지막 것만 적는다. 읽거나 창을 닫거나 앱을 끝내기 전에는 `flush`가 마저 적는다.
    static func setWork(_ v: Work, _ url: URL, film: Bool = false) {
        let p = Place(url: url, film: film)
        lock.lock(); let waits = pending[p] != nil; pending[p] = v; lock.unlock()
        if !waits { pen.async { settle(p) } }
    }
    /// 완성본 out을 source에서 이 편집으로 만들었다고 적는다. 적지 못했으면 false.
    static func finish(_ out: URL, from source: URL, _ w: Work, quality: MovieExport.Quality, pace: Int?) -> Bool {
        do {
            guard let t = try Ties.link(out, from: source, work: JSONEncoder().encode(w), quality: quality.rawValue, pace: pace) else { return false }
            // 배경 사진은 목록에서 빼거나 다른 Mac에서 받은 것일 수 있어, 완성본이 따로 지닌다.
            if let n = w.stage?.picture, let d = PictureStore.data(n) { try? d.write(to: t.picture, options: .atomic) }
            return true
        } catch { NSLog("완성본의 편집을 남기지 못했습니다: %@", error.localizedDescription); return false }
    }
    /// 고치던 것을 새 완성본으로 저장했으면, 앞의 완성본은 저장할 때의 편집으로 돌아간다.
    static func rest(_ film: URL) { flush(); if let t = Ties.find(film) { try? FileManager.default.removeItem(at: t.next) } }
    /// 편집을 적는 자리. 완성본을 이어서 고칠 때는 원본의 편집을 건드리지 않는다.
    private struct Place: Hashable { let url: URL, film: Bool }
    static func flush() { pen.sync {} }
    private static let pen = DispatchQueue(label: "peeko.note", qos: .userInitiated), lock = NSLock()
    nonisolated(unsafe) private static var pending: [Place: Work] = [:]
    private static func settle(_ p: Place) {
        lock.lock(); let v = pending.removeValue(forKey: p); lock.unlock()
        guard let v else { return }
        guard p.film else { write(p.url, \.work, v); return }
        // 되돌려서 저장할 때와 같아졌으면 따로 적지 않는다.
        if v == read(p.url, \.made) { if let t = Ties.find(p.url) { try? FileManager.default.removeItem(at: t.next) } } else { write(p.url, \.next, v) }
    }

    private static func read<T: Decodable>(_ url: URL, _ at: KeyPath<Tie, URL>) -> T? {
        Ties.find(url).flatMap { try? Data(contentsOf: $0[keyPath: at]) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func write<T: Encodable>(_ url: URL, _ at: KeyPath<Tie, URL>, _ v: T) {
        do { try JSONEncoder().encode(v).write(to: Ties.make(url)[keyPath: at], options: .atomic) } catch { NSLog("편집 정보를 남기지 못했습니다: %@", error.localizedDescription) }
    }
}

/// 장면에서 보일 곳만 잘라 화면 크기로 키운다.
final class ZoomPainter: @unchecked Sendable {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    let size: CGSize
    /// macOS가 동영상을 읽을 때 쓰는 색 공간. 얹는 그림도 이것으로 그려야 미리보기와 같은 색으로 저장된다.
    static let film: CGColorSpace = {
        let a: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                                       kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        return CVImageBufferCreateColorSpaceFromAttachments(a as CFDictionary)?.takeRetainedValue() ?? CGColorSpace(name: CGColorSpace.itur_709)!
    }()
    /// 화면이 놓이는 크기.
    var card: CGSize { plate?.card.size ?? size }
    /// 배경이 있으면 화면을 그 자리에 놓고 배경으로 덮는다. 돌려서 보여 주는 동영상은 바로 세워 그린다.
    private let plate: Plate?, cover: CIImage?, upright: CGAffineTransform
    init(size: CGSize, plate: Plate? = nil, transform t: CGAffineTransform = .identity) {
        self.size = size; self.plate = plate
        cover = plate.map { CIImage(cgImage: $0.image, options: [.colorSpace: NSNull()]) }
        // 동영상의 방향은 위에서 아래로, 여기 그림은 아래에서 위로 잰다.
        upright = CGAffineTransform(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: 0, ty: 0)
    }

    /// 왼쪽 위에서 잰 화소 자리 r을 size로 키운 그림.
    static func picture(_ image: CIImage, _ r: CGRect, to size: CGSize) -> CIImage {
        let h = image.extent.height, k = size.height / r.height
        let moved = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: -r.minX, y: -(h - r.maxY)))
        // 크기가 같으면 손대지 않는다.
        if r.size == size { return moved.cropped(to: CGRect(origin: .zero, size: size)) }
        // 글자가 뭉개지지 않게 선명하게 키우는 방식을 쓴다. 가로세로 비율이 조금 다르면 가로를 맞춘다.
        return moved.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: (size.width / r.width) / k])
            .cropped(to: CGRect(origin: .zero, size: size))
    }
    /// mark는 화면 위에 얹을 그림과 자리(화면의 왼쪽 위 기준), face는 그 위에 얹을 얼굴. 배경 아래, 줌 위에 놓인다.
    func paint(_ source: CVPixelBuffer, _ r: CGRect, _ mark: (image: CGImage, frame: CGRect)? = nil, face: CIImage? = nil, signs: ((CIImage) -> CIImage)? = nil, notes: ((CIImage) -> CIImage)? = nil, hole: CGRect? = nil) -> CVPixelBuffer? {
        if pool == nil {
            let a: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: CVPixelBufferGetPixelFormatType(source), kCVPixelBufferWidthKey as String: Int(size.width),
                                    kCVPixelBufferHeightKey as String: Int(size.height), kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
        }
        var out: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else { return nil }
        CVBufferPropagateAttachments(source, out)
        var image = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()])
        func marked(_ i: CIImage) -> CIImage {
            var i = signs?(i) ?? i
            if let mark { i = CIImage(cgImage: mark.image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: mark.frame.minX, y: card.height - mark.frame.maxY)).composited(over: i) }
            if let face { i = face.composited(over: i) }
            return notes?(i) ?? i
        }
        if let plate, let cover {
            if !upright.isIdentity { image = image.transformed(by: upright); image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY)) }
            let home = CGAffineTransform(translationX: plate.card.minX, y: plate.card.minY)
            if let hole, let open = plate.ground?.cut(hole) {
                // 화면이 판보다 작다. 드러난 곳을 배경으로 채운 뒤에 글과 포인터를 얹는다.
                let under = CIImage(cgImage: open, options: [.colorSpace: NSNull()]).composited(over: Self.picture(image, r, to: plate.card.size).transformed(by: home))
                image = marked(under.cropped(to: plate.card).transformed(by: home.inverted())).cropped(to: CGRect(origin: .zero, size: plate.card.size)).transformed(by: home).composited(over: under)
            } else {
                image = marked(Self.picture(image, r, to: plate.card.size)).transformed(by: home)
                image = cover.composited(over: image)
            }
        } else { image = marked(Self.picture(image, r, to: size)) }
        context.render(image, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: nil)
        return out
    }
}
