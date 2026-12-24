import AppKit
import SwiftUI

/// 창 버튼을 도구 막대와 한 줄에 놓는다. 파일 이름은 창 목록과 Mission Control에만 보인다.
@MainActor
final class TitleBar: ObservableObject {
    nonisolated static let height: CGFloat = 46
    /// 창 버튼을 비켜 막대의 내용이 시작할 자리. 전체 화면에서는 버튼이 없어 왼쪽 끝으로 붙는다.
    @Published private(set) var leading: CGFloat = 12
    private weak var window: NSWindow?
    private var watching: [NSObjectProtocol] = []
    private var gaps: [CGFloat] = []
    private var full = false
    /// 창일 때 버튼을 비킨 자리.
    private var spare: CGFloat = 12

    func attach(_ w: NSWindow, content: some View) {
        window = w
        w.styleMask.insert(.fullSizeContentView)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        let host = NSHostingView(rootView: content)
        host.safeAreaRegions = []   // 제목 줄 자리까지 내용으로 쓴다
        w.contentView = host
        let c = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any?, _ run: @escaping @MainActor (TitleBar) -> Void) {
            watching.append(c.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if let self { run(self) } } })
        }
        on(NSWindow.didResizeNotification, w) { $0.place() }
        on(NSWindow.didBecomeKeyNotification, w) { $0.place() }
        on(NSWindow.willEnterFullScreenNotification, w) { $0.full = true; $0.leading = 12; $0.enterCheck() }
        // 돌아오는 동안에도 버튼이 보이므로 자리를 먼저 비운다.
        on(NSWindow.willExitFullScreenNotification, w) { $0.leading = $0.spare }
        on(NSWindow.didExitFullScreenNotification, w) { $0.full = false; $0.place() }
        // 시스템이 버튼을 원래 자리로 되돌리면 다시 맞춘다.
        // 라이트/다크가 바뀔 때는 제목 줄 전체를 다시 배치하므로, 배치가 끝난 뒤에 한 번 더 맞춘다.
        let close = w.standardWindowButton(.closeButton)
        for v in [close, close?.superview, close?.superview?.superview].compactMap({ $0 }) {
            v.postsFrameChangedNotifications = true
            on(NSView.frameDidChangeNotification, v) { $0.place(); $0.placeSoon() }
        }
        look = w.observe(\.effectiveAppearance) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeSoon() } }
        place()
    }
    func detach() { look = nil; watching.forEach(NotificationCenter.default.removeObserver); watching = [] }

    private var look: NSKeyValueObservation?
    private var waiting = false
    private func placeSoon() {
        guard !waiting, !placing else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in self?.waiting = false; self?.place() }
    }
    private var placing = false
    /// macOS가 전체 화면을 거절하면 끝났다는 알림이 오지 않는다. 그대로 창이면 버튼 자리를 되돌린다.
    private func enterCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let w = self.window, self.full, !w.styleMask.contains(.fullScreen) else { return }
            self.full = false; self.place()
        }
    }
    private func place() {
        guard !full, !placing, let window else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        guard buttons.count == 3, let bar = buttons[0].superview, let holder = bar.superview, let frame = holder.superview else { return }
        placing = true
        defer { placing = false }
        if gaps.isEmpty { gaps = buttons.map { $0.frame.minX - buttons[0].frame.minX } }
        let area = CGRect(x: 0, y: frame.bounds.height - Self.height, width: frame.bounds.width, height: Self.height)
        if holder.frame != area { holder.frame = area }
        let size = buttons[0].frame.size, inset = ((Self.height - size.height) / 2).rounded()
        for (b, gap) in zip(buttons, gaps) {
            let p = CGPoint(x: inset + gap, y: (bar.bounds.height - size.height) / 2)
            if b.frame.origin != p { b.setFrameOrigin(p) }
        }
        let end = inset + gaps[2] + size.width + 14
        spare = end
        if leading != end { leading = end }
    }
}

/// 막대의 빈 곳. 끌면 창이 움직이고, 두 번 클릭하면 제목 줄처럼 동작한다.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Area() }
    func updateNSView(_ v: NSView, context: Context) {}
    final class Area: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            guard event.clickCount == 2 else { window.performDrag(with: event); return }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {   // 사용자가 정한 제목 줄 동작
            case "None": break
            case "Minimize": window.performMiniaturize(nil)
            default: window.performZoom(nil)
            }
        }
    }
}
