import AppKit

/// 편집 창의 자리와 크기를 기억해 다음 창을 그대로 연다. 모니터는 기억하지 않고, 지금 포인터가 있는 곳에 연다.
/// 사람이 옮기거나 끌어 바꾼 것만 담는다. 옆 패널이 잠깐 넓힌 것과 전체 화면은 담지 않는다.
@MainActor
final class WindowSeat {
    struct Kept: Equatable {
        /// 직접 바꾼 내용 크기. 바꾼 적이 없으면 nil이고, 그때는 내용에 맞춰 연다. 이미지 창은 한쪽만 정했으면 다른 쪽이 0이다.
        var size: CGSize?
        /// 창의 왼쪽 위. 크기가 달라져도 제목 막대가 같은 곳에 있다.
        var corner: CGPoint?
        init(size: CGSize? = nil, corner: CGPoint? = nil) { self.size = size; self.corner = corner }
        /// 숫자 두 개면 크기만 기억하던 때의 것이다.
        init(_ raw: [Double]?) {
            guard let r = raw, r.count == 2 || r.count == 4, r.allSatisfy(\.isFinite) else { return }
            if r[0] >= 0, r[1] >= 0, r[0] + r[1] > 0 { size = CGSize(width: r[0], height: r[1]) }
            if r.count == 4 { corner = CGPoint(x: r[2], y: r[3]) }
        }
        var raw: [Double] { [size?.width ?? 0, size?.height ?? 0].map(Double.init) + (corner.map { [Double($0.x), Double($0.y)] } ?? []) }
    }
    static func kept(_ key: String, _ store: UserDefaults?) -> Kept { Kept(store?.array(forKey: key) as? [Double]) }

    /// 점검에서 다른 크기의 화면을 흉내 낸다.
    static var trial: [CGRect]?
    static var areas: [CGRect] { trial ?? NSScreen.screens.map(\.visibleFrame) }
    static var locate: () -> CGPoint = { NSEvent.mouseLocation }
    /// 지금 쓰고 있는 모니터. 캡처와 알림처럼 포인터가 있는 곳이다.
    static var desk: CGRect {
        let p = locate()
        if let trial { return trial.first { $0.contains(p) } ?? trial.first ?? .zero }
        return (NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
    }
    /// 창이 있는 화면. 조금 나가 있어도 제목 막대가 보이면 그 화면이고, 둘에 걸쳤으면 제목 막대가 더 많이 있는 쪽이다.
    nonisolated static func holder(_ c: CGPoint, _ width: CGFloat, _ areas: [CGRect]) -> CGRect? {
        func seen(_ a: CGRect) -> CGFloat { let s = a.intersection(CGRect(x: c.x, y: c.y - 30, width: width, height: 30)); return s.isNull ? 0 : s.width * s.height }
        return areas.max { seen($0) < seen($1) }.flatMap { seen($0) > 0 ? $0 : nil }
    }
    /// 제목 막대가 잡아서 옮길 만큼 보이는지.
    nonisolated static func graspable(_ f: CGRect, _ areas: [CGRect]) -> Bool {
        areas.contains { let s = $0.intersection(CGRect(x: f.minX, y: f.maxY - 30, width: f.width, height: 30)); return !s.isNull && s.width >= min(120, f.width) && s.height >= 20 }
    }
    /// 기억한 자리에 이 크기로 놓되 화면 안에 다 들어오게 한다. 자리를 모르거나 그 화면이 없으면 nil.
    /// desk를 주면 다른 모니터에서 기억한 자리를 그 모니터의 같은 쪽으로 옮긴다.
    nonisolated static func frame(_ size: CGSize, _ kept: Kept, _ areas: [CGRect], on desk: CGRect? = nil) -> CGRect? {
        guard var c = kept.corner, var a = holder(c, size.width, areas) else { return nil }
        if let desk, desk != a {
            c = CGPoint(x: desk.minX + (c.x - a.minX) / a.width * desk.width, y: desk.maxY - (a.maxY - c.y) / a.height * desk.height); a = desk
        }
        let w = min(size.width, a.width), h = min(size.height, a.height)
        return CGRect(x: min(max(c.x, a.minX), a.maxX - w), y: min(max(c.y - h, a.minY), a.maxY - h), width: w, height: h)
    }

    /// 창 크기를 바꾼 뜻. 내용보다 작게 두었을 때만 그 크기가 다음 창의 한도가 된다.
    /// 내용이 다 보이고도 남는 창에서는 더 큰 것을 어떻게 볼지 알 수 없으므로, 모자라던 한도만 늘린다. 바꾸지 않은 쪽도 그대로 둔다.
    nonisolated static func limit(_ kept: CGSize?, from was: CGSize, to now: CGSize, need: CGSize) -> CGSize? {
        func side(_ k: CGFloat, _ was: CGFloat, _ now: CGFloat, _ need: CGFloat) -> CGFloat {
            abs(now - was) < 1 ? k : now < need || k > 0 && k < need ? now : k
        }
        let s = CGSize(width: side(kept?.width ?? 0, was.width, now.width, need.width), height: side(kept?.height ?? 0, was.height, now.height, need.height))
        return s == .zero ? nil : s
    }

    private weak var window: NSWindow?, room: PanelRoom?
    private let key: String, store: UserDefaults?
    private let need: (() -> CGSize)?
    private var seen: [NSObjectProtocol] = [], full = false, last = CGSize.zero

    /// 창을 놓고 그 뒤로 사람이 바꾸는 것을 지켜본다. need는 내용이 다 보이는 크기이고, 주면 크기를 한도로만 기억한다.
    init(_ window: NSWindow, _ room: PanelRoom, _ key: String, _ store: UserDefaults?, on desk: CGRect, need: (() -> CGSize)? = nil) {
        self.window = window; self.room = room; self.key = key; self.store = store; self.need = need
        AppWindows.place(window, at: Self.frame(window.frame.size, Self.kept(key, store), Self.areas, on: desk), on: desk)
        last = inside
        func on(_ n: Notification.Name, _ run: @escaping @MainActor (WindowSeat) -> Void) {
            seen.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if let self { run(self) } } })
        }
        on(NSWindow.didMoveNotification) { $0.keep(size: false) }
        on(NSWindow.willStartLiveResizeNotification) { $0.last = $0.inside }
        on(NSWindow.didEndLiveResizeNotification) { $0.keep(size: true) }
        on(NSWindow.willEnterFullScreenNotification) { s in
            s.full = true
            // 전체 화면으로 바뀌지 못했으면 다시 지켜본다.
            Moment.after(3) { [weak s] in if let s, s.window?.styleMask.contains(.fullScreen) == false { s.full = false } }
        }
        on(NSWindow.didExitFullScreenNotification) { $0.full = false }
    }
    func end() { seen.forEach(NotificationCenter.default.removeObserver); seen = [] }

    /// 옆 패널에 내준 폭을 뺀 내용 크기.
    private var inside: CGSize { let s = window?.contentView?.frame.size ?? .zero; return CGSize(width: s.width - (room?.lent ?? 0), height: s.height) }
    private func keep(size resized: Bool) {
        guard let w = window, w.isVisible, !w.isZoomed || resized, !full, !w.styleMask.contains(.fullScreen), room?.moving != true else { return }
        var k = Self.kept(key, store); k.corner = CGPoint(x: w.frame.minX, y: w.frame.maxY)
        if resized { let now = inside; k.size = need.map { Self.limit(k.size, from: last, to: now, need: $0()) } ?? now; last = now }
        store?.set(k.raw, forKey: key)
    }
}
