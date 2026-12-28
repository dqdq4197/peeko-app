import AppKit
import CoreImage
import ScreenCaptureKit

/// 녹화할 창 하나.
struct FilmTarget: Equatable {
    let id: CGWindowID, pid: pid_t, name: String
    static func of(_ id: CGWindowID) -> FilmTarget? {
        guard let w = SeenWindow.one(id) else { return nil }
        return FilmTarget(id: id, pid: w.pid, name: w.owner)
    }
    @MainActor var icon: NSImage? { NSRunningApplication(processIdentifier: pid)?.icon }
}

/// 화면에 있는 창 하나의 모습. 자리는 CoreGraphics의 전체 화면 좌표(왼쪽 위 원점, pt)다.
struct SeenWindow: Equatable {
    var id: CGWindowID, pid: pid_t, layer = 0, frame: CGRect, shown = true, titled = false, owner = ""

    init(id: CGWindowID, pid: pid_t, layer: Int = 0, frame: CGRect, shown: Bool = true, titled: Bool = false, owner: String = "") {
        self.id = id; self.pid = pid; self.layer = layer; self.frame = frame; self.shown = shown; self.titled = titled; self.owner = owner
    }
    private init?(_ i: [String: Any]) {
        guard let id = i[kCGWindowNumber as String] as? CGWindowID, let pid = i[kCGWindowOwnerPID as String] as? pid_t,
              let b = i[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
        self.init(id: id, pid: pid, layer: i[kCGWindowLayer as String] as? Int ?? 0, frame: r, shown: i[kCGWindowIsOnscreen as String] as? Bool ?? false,
                  titled: (i[kCGWindowName as String] as? String)?.isEmpty == false, owner: i[kCGWindowOwnerName as String] as? String ?? "")
    }
    /// 창 하나만 물으면 macOS는 화면에 보이는 창만 답한다. 최소화하거나 앱을 숨긴 창을 닫힌 것으로 알지 않게 전체에서 다시 찾는다.
    static func one(_ id: CGWindowID) -> SeenWindow? { list([.optionIncludingWindow], id).first { $0.id == id } ?? all().first { $0.id == id } }
    static func all() -> [SeenWindow] { list([.optionAll], kCGNullWindowID) }
    private static func list(_ o: CGWindowListOption, _ id: CGWindowID) -> [SeenWindow] {
        (CGWindowListCopyWindowInfo(o, id) as? [[String: Any]] ?? []).compactMap(SeenWindow.init)
    }
}

/// 창 하나만 담을 때 무엇을 빼고 무엇을 남길지 정한다.
/// 창만 골라 찍으면 macOS가 창 단추 자리에 화면 공유 표시를 올리고 그것까지 찍힌다. 그래서 화면을 찍되 나머지를 모두 뺀다. 그러면 메뉴처럼 창에 딸려 뜨는 것도 함께 담긴다.
struct FilmCrowd: Equatable {
    /// 같은 앱에서 빼야 할 다른 창.
    var strangers = Set<CGWindowID>()
    /// 화면에 창을 띄운 앱들. 새 앱이 나타나면 다시 정해야 한다.
    var owners = Set<pid_t>()
    /// 메뉴나 대화 상자처럼 창에 딸린 것이 떠 있는지.
    var popups = false
    /// 빼야 할 창이 녹화하는 창 위에 겹쳐 있는지 보려고 자리도 적어 둔다.
    var covers = Set<CGWindowID>()
    /// 녹화하는 창과 겹친 창을 가진 다른 앱.
    var guests = Set<pid_t>()

    /// first는 녹화를 시작할 때 이미 있던 창들. 나중에 창 안쪽에 뜬 작은 창은 딸린 창으로 보고 남긴다.
    static func sort(_ all: [SeenWindow], target: CGWindowID, first: Set<CGWindowID>) -> FilmCrowd {
        var c = FilmCrowd()
        guard let me = all.first(where: { $0.id == target }) else { return c }
        for w in all where w.id != target {
            if w.shown { c.owners.insert(w.pid) }
            guard w.pid == me.pid else { if w.shown, w.frame.intersects(me.frame) { c.guests.insert(w.pid) }; continue }
            let small = w.frame.width * w.frame.height < me.frame.width * me.frame.height * 0.9
            let inside = me.frame.insetBy(dx: -40, dy: -40).contains(w.frame) && small && !first.contains(w.id)
            // Peeko의 창을 녹화할 때는 우리가 화면에 띄운 표시가 딸린 창처럼 담기지 않게 한다. 101은 메뉴다.
            if w.pid == getpid(), w.layer != 0, w.layer != 101 { c.strangers.insert(w.id); continue }
            if w.layer == 0, w.shown ? !inside : w.titled {
                c.strangers.insert(w.id)
                if w.shown, w.frame.intersects(me.frame) { c.covers.insert(w.id) }
            } else if w.shown { c.popups = true }
        }
        return c
    }
}

/// 창을 영상의 정해진 크기 안에 놓는 셈. 영상 크기는 처음 그대로 두고, 창이 커지면 비율을 지켜 줄이고 작아지면 가운데에 둔다.
struct FilmSeat: Equatable {
    /// 영상의 크기(화소)와 1pt에 든 화소.
    let canvas: CGSize, density: CGFloat
    init(_ size: CGSize, density: CGFloat) {
        self.density = density
        canvas = CGSize(width: max(2, Int(size.width * density) / 2 * 2), height: max(2, Int(size.height * density) / 2 * 2))
    }
    /// 창이 놓일 자리(화소, 왼쪽 위 원점).
    func place(_ size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        // 화소를 짝수로 맞추느라 잘린 한 줄 때문에 전체를 줄이지 않는다.
        let k = min(density, (canvas.width + 1) / size.width, (canvas.height + 1) / size.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: max(0, ((canvas.width - w) / 2).rounded()), y: max(0, ((canvas.height - h) / 2).rounded()), width: w, height: h)
    }
    /// 화면의 점(Cocoa 좌표)이 영상에서 차지하는 자리. 0에서 1, 왼쪽 위 원점.
    func spot(_ p: CGPoint, window r: CGRect) -> CGPoint {
        let to = place(r.size)
        return CGPoint(x: (to.minX + (p.x - r.minX) / max(1, r.width) * to.width) / canvas.width, y: (to.minY + (r.maxY - p.y) / max(1, r.height) * to.height) / canvas.height)
    }

    /// 이 장면에서 창이 있는 곳(화면 안 좌표). 창을 끄는 동안에도 떨리지 않게, 따로 물어본 자리(asked)보다 장면에 함께 온 테두리(bounds)를 믿는다.
    static func find(_ bounds: CGRect, asked: CGRect, popups: Bool, screen: CGSize) -> CGRect {
        var r = bounds
        // 화면 끝에 걸치면 테두리가 잘려서 온다. 잘린 쪽을 되살린다.
        if r.width < asked.width - 0.5 {
            if asked.minX < 0, r.minX <= 0.5 { r.origin.x = r.maxX - asked.width; r.size.width = asked.width } else if r.maxX >= screen.width - 0.5 { r.size.width = asked.width }
        }
        if r.height < asked.height - 0.5 {
            if asked.minY < 0, r.minY <= 0.5 { r.origin.y = r.maxY - asked.height; r.size.height = asked.height } else if r.maxY >= screen.height - 0.5 { r.size.height = asked.height }
        }
        let same = abs(r.width - asked.width) < 1 && abs(r.height - asked.height) < 1
        return same || !popups ? r : asked
    }
}

/// 창이 제 모습인지, Dock이나 스테이지 매니저 옆자리로 비켜서는 중인지 가린다.
/// 스테이지 매니저가 옆에 작게 세워 둔 창도 macOS는 보이는 창이라고 알려 주므로 움직임으로 안다. 손으로 크기를 바꾸면 맞은편 변이 그대로지만, 비켜설 때는 네 변이 함께 움직이며 줄어든다.
/// Dock으로 들어갈 때는 휘면서 먼저 커지므로, 한꺼번에 커지는 것도 멈출 때까지 기다린다.
struct FilmEye {
    enum View { case live, held, stowed }
    /// 마지막으로 본 제 모습.
    private(set) var settled: CGRect
    /// 크기가 변하지 않은 채로 마지막에 본 모습. 비켜서기 시작했다고 알아챘을 때는 이미 조금 휘어 있어 여기로 되돌린다.
    private(set) var calm: CGRect
    private(set) var last = View.live
    private var stowed = false, mark: (rect: CGRect, time: Double)?
    private var sized: (rect: CGRect, since: Double)
    init(_ r: CGRect) { settled = r; calm = r; sized = (r, -.infinity) }

    static func same(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.width - b.width) <= 1.5 && abs(a.height - b.height) <= 1.5 }
    private static func anchored(_ a: CGRect, _ b: CGRect) -> Bool {
        (abs(a.minX - b.minX) <= 1.5 || abs(a.maxX - b.maxX) <= 1.5) && (abs(a.minY - b.minY) <= 1.5 || abs(a.maxY - b.maxY) <= 1.5)
    }
    /// 처음 보는 자리인지 살펴 제 모습이면 live. 비켜서는 중이면 held, 비켜서 있으면 stowed.
    mutating func see(_ r: CGRect, at time: Double, in screen: CGRect) -> View {
        last = look(r, at: time, in: screen)
        return last
    }
    /// 최소화하거나 옆으로 비켜서는 중인지. 닫히는 창도 줄어들며 사라지지만 2%쯤만 줄어든다. 비켜서는 창은 아주 작아진다.
    var leaving: Bool { last == .stowed || last == .held && mark.map { $0.rect.width < settled.width * 0.8 || $0.rect.height < settled.height * 0.8 } == true }
    /// 새 장면 없이 가만히 있으면 지금 모습을 믿는다.
    mutating func rest() { if mark == nil, !stowed { calm = settled } }
    private mutating func look(_ r: CGRect, at time: Double, in screen: CGRect) -> View {
        let small = r.width * r.height, full = settled.width * settled.height
        if Self.same(r, settled) || (mark == nil && !stowed && Self.anchored(r, settled)) {
            // 휘는 도중에도 같은 크기가 잇달아 올 수 있어 잠시 그대로인 것만 믿는다.
            if !Self.same(r, sized.rect) { sized = (r, time) }
            if time - sized.since >= 0.1 { calm = r }
            settled = r; mark = nil; stowed = false
            return .live
        }
        if mark == nil { settled = calm }
        if mark == nil || !Self.same(mark!.rect, r) { mark = (r, time) }
        let still = time - mark!.time
        let edge = min(r.minX - screen.minX, screen.maxX - r.maxX, r.minY - screen.minY, screen.maxY - r.maxY) < 60
        if small < full * 0.35, edge {
            if still >= 0.1 { stowed = true }
        } else if still >= 0.2 {
            // 다른 크기로 자리를 잡았다.
            settled = r; calm = r; sized = (r, -.infinity); mark = nil; stowed = false
            return .live
        }
        return stowed ? .stowed : .held
    }
}

/// 화면 두 겹을 영상 한 장으로 만든다. 아래는 창, 위는 포인터와 강조처럼 우리가 얹는 것이다. 한 직렬 큐에서만 만진다.
final class FilmMixer {
    struct Layer { var buffer: CVPixelBuffer, density: CGFloat }
    /// 창 위에 얹는 것. 적은 차례대로 쌓는다.
    enum Extra: CaseIterable { case keys, face, pointer }
    /// 얹는 것의 장면과 그때 그 창이 있던 자리. 포인터는 화면의 제자리가 맞으므로 자리가 없다.
    struct Top { var layer: Layer, frame: CGRect? }
    let seat: FilmSeat
    var base: Layer?, extras: [Extra: Top] = [:]
    /// 내 모습이 붙은 구석(0에서 1, 왼쪽 위 원점).
    var corner = CGPoint(x: 1, y: 1)
    /// 지금 장면에서 창이 있는 곳(화면 안 좌표, 왼쪽 위 원점, pt).
    private(set) var window = CGRect.zero
    /// 따로 물어본 창의 자리(화면 안 좌표)와, 딸린 창이 떠 있는지. 장면과 크기가 다르면 그 자리에서 다시 묻는다.
    var asked: CGRect
    /// 창의 크기가 그대로이던 마지막 장면.
    private var calm: (layer: Layer, window: CGRect)?, took = 0.0
    private var eye: FilmEye, odd: Double?, pending: (layer: Layer, bounds: CGRect?)?
    var popups = false
    private(set) var screen = CGSize.zero
    private var ask: () -> CGRect? = { nil }, display: CGDirectDisplayID?
    /// 새 장면을 받으면 안 되는 까닭들.
    var holds = Set<FilmHold>()
    /// 창의 장면을 받는지, 새로 그리는지, 얹는 것을 받는지.
    var takes: Bool { holds.isDisjoint(with: [.hidden, .moving, .covered]) }
    var draws: Bool { holds.isDisjoint(with: [.hidden, .moving]) }
    var wears: Bool { holds.isDisjoint(with: [.moving, .crowning]) }
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private let ground: CIImage

    init(_ seat: FilmSeat, at r: CGRect, dark: Bool) {
        self.seat = seat; asked = r; eye = FilmEye(r)
        let g: CGFloat = dark ? 0.14 : 0.945
        ground = CIImage(color: CIColor(red: g, green: g, blue: g)).cropped(to: CGRect(origin: .zero, size: seat.canvas))
        CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: Int(seat.canvas.width), kCVPixelBufferHeightKey: Int(seat.canvas.height),
                                           kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &pool)
    }
    /// 찍는 화면이나 창이 바뀌었다. 옛 화면에서 찍은 얹는 것은 버린다.
    func move(to s: FilmFeed.Stand) { if s.display != display { extras = [:] }; display = s.display; screen = s.screen; ask = s.ask; if let r = ask() { asked = r } }
    /// 창의 새 장면. bounds는 장면에 함께 온 테두리다. 쓰지 않을 장면이면 false.
    func take(_ b: Layer, bounds: CGRect?, at time: Double) -> Bool {
        guard !vacant(b, bounds) else { return false }
        guard takes, let r = find(bounds, at: time), r.width > 1, r.height > 1 else { pending = (b, bounds); return false }
        guard eye.see(r, at: time, in: CGRect(origin: .zero, size: screen)) == .live else {
            pending = (b, bounds)
            // 휘기 시작한 장면이 남지 않게 반듯하던 장면으로 되돌린다.
            guard let c = calm, !FilmEye.same(c.window, window) else { return false }
            base = c.layer; window = c.window
            return true
        }
        base = b; window = r; pending = nil; took = time
        if calm == nil || FilmEye.same(eye.calm, r) { calm = (b, r) }
        return true
    }
    /// 창이 사라진 뒤의 빈 장면인지. 그때는 테두리가 화면 전체로 온다. 마지막 장면을 지우지 않게 받지 않는다.
    private func vacant(_ b: Layer, _ bounds: CGRect?) -> Bool {
        guard let bounds, bounds.width >= screen.width - 1, bounds.height >= screen.height - 1 else { return false }
        CVPixelBufferLockBaseAddress(b.buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b.buffer, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b.buffer) else { return false }
        let w = CVPixelBufferGetWidth(b.buffer), h = CVPixelBufferGetHeight(b.buffer), row = CVPixelBufferGetBytesPerRow(b.buffer), r = asked.intersection(CGRect(origin: .zero, size: screen))
        guard !r.isNull else { return false }
        for i in 1..<8 { for j in 1..<8 {
            let x = Int((r.minX + r.width * CGFloat(i) / 8) * b.density), y = Int((r.minY + r.height * CGFloat(j) / 8) * b.density)
            if x < w, y < h, p.load(fromByteOffset: y * row + x * 4 + 3, as: UInt8.self) > 0 { return false }
        } }
        return true
    }
    /// 미뤄 둔 장면을 다시 본다. 창이 멈추면 새 장면이 오지 않기 때문이다.
    func retry(at time: Double) -> Bool {
        if let pending { return take(pending.layer, bounds: pending.bounds, at: time) }
        // 창이 가만히 있으면 새 장면이 오지 않으므로 지금 것이 반듯한 장면이다.
        if let base, draws, time - took > 0.1 { eye.rest(); calm = (base, window) }
        return false
    }
    private func find(_ bounds: CGRect?, at time: Double) -> CGRect? {
        guard let bounds else { return asked }
        var r = FilmSeat.find(bounds, asked: asked, popups: popups, screen: screen)
        if !FilmEye.same(r, asked), let now = ask() { asked = now; r = FilmSeat.find(bounds, asked: asked, popups: popups, screen: screen) }
        // 창은 그대로인데 테두리만 커졌으면 같은 앱의 다른 창이 막 뜬 것이다. 위에 겹쳤는지 알게 될 때까지 잠시 기다린다.
        guard FilmEye.same(asked, eye.settled), r.width > asked.width + 1.5 || r.height > asked.height + 1.5 else { odd = nil; return r }
        let from = odd ?? time
        odd = from
        return time - from < 0.2 ? nil : asked
    }

    /// 한 장을 만든다. clean이면 포인터와 강조, 내 모습을 뺀 것도 함께 만든다.
    func mix(clean: Bool) -> (main: CVPixelBuffer, clean: CVPixelBuffer?)? {
        guard let base, let main = draw(base, Extra.allCases) else { return nil }
        return (main, clean ? draw(base, [.keys]) : nil)
    }
    /// 얹는 창은 녹화하는 창을 한 박자 늦게 따라온다. 그만큼을 되돌려 늘 같은 구석에 붙어 있게 한다.
    func shift(_ e: Extra) -> CGSize {
        guard let f = extras[e]?.frame else { return .zero }
        let a = e == .face ? corner : CGPoint(x: 0.5, y: 1)
        return CGSize(width: window.minX - f.minX + a.x * (window.width - f.width), height: window.minY - f.minY + a.y * (window.height - f.height))
    }
    private func draw(_ base: Layer, _ over: [Extra]) -> CVPixelBuffer? {
        let layers = [(base, CGSize.zero)] + over.compactMap { e in extras[e].map { ($0.layer, shift(e)) } }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return nil }
        let to = seat.place(window.size), h = seat.canvas.height
        var image = ground
        for (l, by) in layers {
            let window = window.offsetBy(dx: -by.width, dy: -by.height)
            // CoreImage는 왼쪽 아래에서 센다.
            let k = l.density, tall = CGFloat(CVPixelBufferGetHeight(l.buffer)), zoom = to.width / (window.width * k)
            let from = CGRect(x: window.minX * k, y: tall - window.maxY * k, width: window.width * k, height: window.height * k)
            var i = CIImage(cvPixelBuffer: l.buffer, options: [.colorSpace: NSNull()]).cropped(to: from)
            if abs(zoom - 1) < 0.002 {
                // 줄이지 않을 때는 화소를 그대로 옮긴다.
                i = i.transformed(by: CGAffineTransform(translationX: (to.minX - from.minX).rounded(), y: (h - to.maxY - from.minY).rounded()), highQualityDownsample: false)
            } else {
                i = i.transformed(by: CGAffineTransform(translationX: -from.minX, y: -from.minY).concatenating(CGAffineTransform(scaleX: zoom, y: to.height / from.height))
                    .concatenating(CGAffineTransform(translationX: to.minX, y: h - to.maxY)), highQualityDownsample: true)
            }
            image = i.composited(over: image)
        }
        context.render(image, to: out, bounds: CGRect(origin: .zero, size: seat.canvas), colorSpace: nil)
        // 값을 그대로 담게, 영상에 적는 것과 같은 색이라고 적어 둔다.
        for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            CVBufferSetAttachment(out, k, v, .shouldPropagate)
        }
        return out
    }
}

/// 녹화하는 동안 창을 지켜본다. 옮기고, 숨고, 닫히는 것을 알린다.
@MainActor
final class WindowWatch {
    enum State { case here, hidden, gone }
    /// 지금 담는 창. 탭은 저마다 다른 창이라, 탭을 바꾸면 바뀐다.
    private(set) var target: FilmTarget
    private(set) var state: State
    var seen: Bool { state == .here }
    /// Cocoa 좌표의 창 자리. 비켜서 있는 동안에는 비켜서기 전의 자리다.
    private(set) var frame: CGRect
    private(set) var crowd: FilmCrowd
    let first: Set<CGWindowID>
    var onMove: (CGRect) -> Void = { _ in }
    var onState: (State) -> Void = { _ in }
    /// 뺄 것이 달라졌다.
    var onCrowd: (FilmCrowd) -> Void = { _ in }
    var onTurn: (FilmTarget) -> Void = { _ in }
    var onTick: () -> Void = {}
    /// 창이 닫힌 때. 닫힌 줄은 조금 뒤에야 알므로, 그 사이의 멈춘 장면을 영상에서 뺀다.
    private(set) var ended: Double?
    private var timer: Timer?, missing = 0, eye: FilmEye
    /// 화면에서 사라진 때와, 크기가 휘기 시작한 때. 줄어들며 닫히는 창은 줄기 시작한 때에 닫힌 것으로 본다.
    private var left: Double?, bent: Double?, desk: NSObjectProtocol?
    /// 닫힌 것이 아니라 숨은 것이라고 알게 됐는지.
    private(set) var kept = false
    /// 창을 더는 찾을 수 없게 된 때.
    private var lost: Double?
    /// 담는 창과 똑같은 자리에 함께 보이던 같은 앱의 창과 본 횟수. 겹쳐 둔 다른 창이지 탭이 아니다.
    private var beside: [CGWindowID: Int] = [:]
    /// 막 탭이 바뀌었으면 그 전의 창과 바뀐 때. 새 창을 찍을 준비는 바로 하되, 데스크탑을 옮긴 것이 아닌지 잠시 본 뒤에 담는다.
    private var turn: (from: FilmTarget, at: Double)?
    /// 다른 데스크탑으로 넘어간 때.
    var turned = -Double.infinity
    private let hides: () -> Bool
    /// 점검에서는 정해 둔 창을 보여 준다.
    private let look: (CGWindowID) -> SeenWindow?, lookAll: () -> [SeenWindow]

    init?(_ t: FilmTarget, look: @escaping (CGWindowID) -> SeenWindow? = SeenWindow.one, all: @escaping () -> [SeenWindow] = SeenWindow.all, hides: (() -> Bool)? = nil) {
        guard let w = look(t.id) else { return nil }
        self.hides = hides ?? { NSRunningApplication(processIdentifier: t.pid)?.isHidden == true }
        target = t; self.look = look; lookAll = all; frame = Self.cocoa(w.frame); state = w.shown ? .here : .hidden; eye = FilmEye(frame)
        let now = all()
        first = Set(now.filter { $0.pid == t.pid && $0.shown }.map(\.id))
        crowd = FilmCrowd.sort(now, target: t.id, first: first)
    }
    static func cocoa(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height) }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); timer = t
        desk = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.turned = Moment.now } }
    }
    func stop() {
        timer?.invalidate(); timer = nil
        if let desk { NSWorkspace.shared.notificationCenter.removeObserver(desk) }; desk = nil
    }
    /// 화면에서 사라진 창이 닫히지 않고 숨은 것인지. 닫은 창을 지우지 않고 들고 있는 앱이 있어 창이 남아 있는 것만으로는 알 수 없다.
    private func hiding(since t: Double) -> Bool { eye.leaving || hides() || abs(turned - t) < 1.5 }
    /// 담는 창과 똑같은 자리에 보이는 같은 앱의 다른 창들.
    private func stacked(_ all: [SeenWindow]) -> [SeenWindow] {
        all.filter { $0.id != target.id && $0.pid == target.pid && $0.shown && $0.layer == 0 && FilmEye.same($0.frame, frame) && abs($0.frame.minX - frame.minX) <= 1.5 && abs(Self.cocoa($0.frame).minY - frame.minY) <= 1.5 }
    }
    /// 탭을 바꾸거나 닫으면 보이던 창이 사라지고 같은 자리에 다른 창이 나타난다. 그 창으로 넘어갔으면 true.
    private func turning(at t: Double) -> Bool {
        guard let w = stacked(lookAll()).first(where: { beside[$0.id, default: 0] < 3 }) else { return false }
        turn = (target, t)
        go(to: FilmTarget(id: w.id, pid: w.pid, name: target.name), at: w.frame)
        if state == .hidden { onState(state) } else { set(.hidden) }
        return true
    }
    private func go(to t: FilmTarget, at r: CGRect?) {
        target = t; left = nil; lost = nil; bent = nil; missing = 0
        // 겹쳐 둔 창은 잊지 않는다. 옆 탭이 곧바로 닫혀도 그 창으로 넘어가면 안 된다.
        beside[t.id] = nil
        if let r { frame = Self.cocoa(r); eye = FilmEye(frame) }
        crowd = FilmCrowd.sort(lookAll(), target: t.id, first: first)
        onTurn(t)
    }
    /// 넘어간 것이 맞는지 본다. 데스크탑을 옮긴 것이었으면 되돌아가고, 아직 기다려야 하면 true.
    private func proving(at t: Double) -> Bool {
        guard let was = turn else { return false }
        if abs(turned - was.at) < 1.5 {
            turn = nil; go(to: was.from, at: nil); left = was.at; kept = true; onState(state)
            return true
        }
        if t - was.at >= 0.6 { turn = nil }
        return t - was.at < 0.15
    }
    /// 다른 탭으로 넘어가는 중. 숨은 것과 달리 곧 이어진다.
    var passing: Bool { turn != nil && state == .hidden }
    private func end(at t: Double) { ended = t; set(.gone) }

    func tick(at given: Double? = nil) {
        let time = given ?? Moment.now
        guard state != .gone else { return }
        defer { onTick() }
        if proving(at: time) { return }
        guard let w = look(target.id), w.pid == target.pid else {
            // 한 번 못 찾았다고 끝내지 않는다.
            missing += 1
            let from = lost ?? bent ?? time
            lost = from
            if !kept { kept = hiding(since: from) }
            if !kept, turning(at: time) { return }
            if missing >= 3 { end(at: (kept ? nil : left) ?? from) }
            return
        }
        missing = 0; lost = nil
        guard w.shown else {
            let from = left ?? bent ?? time
            left = from
            if !kept { kept = hiding(since: from) }
            if kept { bent = nil } else if turning(at: time) { return }
            set(.hidden)
            if !kept, time - from >= 0.8 { end(at: from) }
            return
        }
        left = nil; kept = false
        let r = Self.cocoa(w.frame)
        switch eye.see(r, at: time, in: WindowRig.home(of: r)?.frame ?? .infinite) {
        case .held:
            bent = bent ?? time
            if frame != eye.settled { frame = eye.settled; onMove(frame) }
            return
        case .stowed: bent = nil; set(.hidden); return
        case .live: bent = nil; set(.here)
        }
        if r != frame { frame = r; onMove(r) }
        // 새로 뜬 창이 영상에 비치지 않게 매번 살핀다.
        let all = lookAll(), c = FilmCrowd.sort(all, target: target.id, first: first)
        beside = stacked(all).reduce(into: [:]) { $0[$1.id] = beside[$1.id, default: 0] + 1 }
        if c != crowd { crowd = c; onCrowd(c) }
    }
    private func set(_ s: State) { if s != state { state = s; onState(s) } }
}

extension Capture {
    /// 창 하나와 거기에 딸려 뜨는 것만 남긴 화면.
    static func filter(only t: FilmTarget, strangers: Set<CGWindowID>, on display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        // 이름 없는 앱과 같은 앱이 하나 더 켜져 있을 때는 앱으로 뺄 수 없어 창마다 뺀다.
        let same = content.applications.first { $0.processID == t.pid }?.bundleIdentifier ?? ""
        let apps = content.applications.filter { $0.processID != t.pid && $0.bundleIdentifier != "" && $0.bundleIdentifier != same }, out = Set(apps.map(\.processID))
        let windows = content.windows.filter { w in
            guard w.windowID != t.id else { return false }
            guard let p = w.owningApplication?.processID else { return true }
            return p == t.pid ? strangers.contains(w.windowID) : !out.contains(p)
        }
        let f = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: windows)
        if #available(macOS 14.2, *) { f.includeMenuBar = false }
        return f
    }
    /// 다른 앱의 소리를 뺀다. 그 앱만 골라 넣으면 더 정확하지만, macOS가 그 앱의 창 단추를 화면 공유 표시로 바꿔 그려 영상에 늘 찍힌다.
    /// 대신 목록에 나오지 않는, 창 없는 프로그램의 소리는 뺄 수 없다.
    static func filter(voice t: FilmTarget, on display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID != t.pid && $0.bundleIdentifier != "" }, exceptingWindows: [])
    }
    /// 우리가 얹는 창만 담은 화면.
    static func filter(ours ids: Set<CGWindowID>, on display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        SCContentFilter(display: display, including: content.windows.filter { ids.contains($0.windowID) })
    }
}
