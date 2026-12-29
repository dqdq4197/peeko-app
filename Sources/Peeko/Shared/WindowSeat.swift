import AppKit

/// 편집 창의 자리와 크기를 기억해 다음 창을 그대로 연다.
/// 사람이 옮기거나 끌어 바꾼 것만 담는다. 옆 패널이 잠깐 넓힌 것과 전체 화면은 담지 않는다.
@MainActor
final class WindowSeat {
    struct Kept: Equatable {
        /// 직접 바꾼 내용 크기. 바꾼 적이 없으면 nil이고, 그때는 내용에 맞춰 연다.
        var size: CGSize?
        /// 창의 왼쪽 위. 크기가 달라져도 제목 막대가 같은 곳에 있다.
        var corner: CGPoint?
        init(size: CGSize? = nil, corner: CGPoint? = nil) { self.size = size; self.corner = corner }
        /// 숫자 두 개면 크기만 기억하던 때의 것이다.
        init(_ raw: [Double]?) {
            guard let r = raw, r.count == 2 || r.count == 4, r.allSatisfy(\.isFinite) else { return }
            if r[0] > 0, r[1] > 0 { size = CGSize(width: r[0], height: r[1]) }
            if r.count == 4 { corner = CGPoint(x: r[2], y: r[3]) }
        }
        var raw: [Double] { [size?.width ?? 0, size?.height ?? 0].map(Double.init) + (corner.map { [Double($0.x), Double($0.y)] } ?? []) }
    }
    static func kept(_ key: String, _ store: UserDefaults?) -> Kept { Kept(store?.array(forKey: key) as? [Double]) }

    /// 점검에서 다른 크기의 화면을 흉내 낸다.
    static var trial: [CGRect]?
    static var areas: [CGRect] { trial ?? NSScreen.screens.map(\.visibleFrame) }
    /// 기억한 자리가 있는 화면. 그 모니터가 없어졌으면 지금 화면.
    static func area(_ kept: Kept) -> CGRect {
        let main = trial?.first ?? (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        return kept.corner.flatMap { holder($0, areas) } ?? main
    }
    nonisolated static func holder(_ c: CGPoint, _ areas: [CGRect]) -> CGRect? {
        // 창이 화면 왼쪽이나 아래로 조금 나가 있어도 제목 막대가 보이면 그 화면이다.
        areas.first { $0.intersects(CGRect(x: c.x, y: c.y - 30, width: 160, height: 30)) }
    }
    /// 제목 막대가 잡아서 옮길 만큼 보이는지.
    nonisolated static func graspable(_ f: CGRect, _ areas: [CGRect]) -> Bool {
        areas.contains { let s = $0.intersection(CGRect(x: f.minX, y: f.maxY - 30, width: f.width, height: 30)); return !s.isNull && s.width >= min(120, f.width) && s.height >= 20 }
    }
    /// 기억한 자리에 이 크기로 놓되 화면 안에 다 들어오게 한다. 자리를 모르거나 그 화면이 없으면 nil.
    nonisolated static func frame(_ size: CGSize, _ kept: Kept, _ areas: [CGRect]) -> CGRect? {
        guard let c = kept.corner, let a = holder(c, areas) else { return nil }
        let w = min(size.width, a.width), h = min(size.height, a.height)
        return CGRect(x: min(max(c.x, a.minX), a.maxX - w), y: min(max(c.y - h, a.minY), a.maxY - h), width: w, height: h)
    }

    private weak var window: NSWindow?, room: PanelRoom?
    private let key: String, store: UserDefaults?
    private var seen: [NSObjectProtocol] = [], full = false

    /// 창을 놓고 그 뒤로 사람이 바꾸는 것을 지켜본다.
    init(_ window: NSWindow, _ room: PanelRoom, _ key: String, _ store: UserDefaults?) {
        self.window = window; self.room = room; self.key = key; self.store = store
        AppWindows.place(window, at: Self.frame(window.frame.size, Self.kept(key, store), Self.areas))
        func on(_ n: Notification.Name, _ run: @escaping @MainActor (WindowSeat) -> Void) {
            seen.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if let self { run(self) } } })
        }
        on(NSWindow.didMoveNotification) { $0.keep(size: false) }
        on(NSWindow.didEndLiveResizeNotification) { $0.keep(size: true) }
        on(NSWindow.willEnterFullScreenNotification) { s in
            s.full = true
            // 전체 화면으로 바뀌지 못했으면 다시 지켜본다.
            Moment.after(3) { [weak s] in if let s, s.window?.styleMask.contains(.fullScreen) == false { s.full = false } }
        }
        on(NSWindow.didExitFullScreenNotification) { $0.full = false }
    }
    func end() { seen.forEach(NotificationCenter.default.removeObserver); seen = [] }

    private func keep(size resized: Bool) {
        guard let w = window, w.isVisible, !w.isZoomed || resized, !full, !w.styleMask.contains(.fullScreen), room?.moving != true else { return }
        var k = Self.kept(key, store); k.corner = CGPoint(x: w.frame.minX, y: w.frame.maxY)
        if resized, let s = w.contentView?.frame.size { k.size = CGSize(width: s.width - (room?.lent ?? 0), height: s.height) }
        store?.set(k.raw, forKey: key)
    }
}
