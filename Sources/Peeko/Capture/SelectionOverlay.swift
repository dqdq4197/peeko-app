import AppKit

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    static func overlay(frame: CGRect, level: NSWindow.Level) -> KeyPanel {
        let p = KeyPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.level = level
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

enum SelectionResult {
    case area(CGRect, NSScreen, CGImage)
    case window(CGWindowID, NSScreen)
    case adjusted(AreaAction, CGRect, NSScreen, CGImage, delay: Int)
    /// 창 하나를 따라가며 녹화한다. 자리는 지금 창이 있는 곳이다.
    case film(AreaAction, FilmTarget, CGRect, NSScreen)
}
enum AreaAction { case capture, record, recordGIF, scroll, text }

/// 모든 화면을 먼저 찍어 고정한 뒤, 그 위에서 영역이나 창을 고르게 한다.
@MainActor
final class SelectionOverlay {
    enum Mode {
        case area, window, adjust, record
        /// 영역을 놓은 뒤에도 고칠 수 있고 아래에 막대가 붙는다.
        var editable: Bool { self == .adjust || self == .record }
    }
    private static var current: SelectionOverlay?
    /// 마지막으로 고를 때 ⌃를 누르고 있었는지. 그러면 클립보드에만 복사한다.
    private(set) static var copies = false

    /// 마지막으로 창을 고를 때 ⇧를 누르고 있었는지. 그러면 창 둘레를 다른 모양으로 찍는다.
    private(set) static var swaps = false

    /// 고르기 시작할 때의 포인터. 고르느라 움직인 자리가 아니라 단축키를 누른 때의 자리다.
    private(set) static var pointer: PointerSnap?

    private var panels: [KeyPanel] = []
    private var continuation: CheckedContinuation<SelectionResult?, Never>?

    static func pick(_ mode: Mode, hint: String, initial: CGRect? = nil, window: CGWindowID? = nil, resume: Bool = false, takesWindow: Bool = false, copies: Bool = true, style: WindowStyle? = nil, pointer: Bool = false) async throws -> SelectionResult? {
        guard current == nil else { return nil }
        let overlay = SelectionOverlay()
        current = overlay
        defer { current = nil }
        Self.pointer = pointer ? PointerSnap.take() : nil
        let content = try await Capture.content()
        var shots: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            shots.append((screen, try await Capture.image(of: screen, content: content)))
        }
        return await overlay.run(mode, shots: shots, hint: hint, initial: initial, window: window, resume: resume, takesWindow: takesWindow, allowsCopy: copies, style: style)
    }

    private func run(_ mode: Mode, shots: [(NSScreen, CGImage)], hint: String, initial: CGRect?, window: CGWindowID?, resume: Bool, takesWindow: Bool, allowsCopy: Bool, style: WindowStyle?) async -> SelectionResult? {
        let windows = Capture.windowsFrontToBack()
        for (screen, image) in shots {
            let panel = KeyPanel.overlay(frame: screen.frame, level: .screenSaver)
            let view = SelectionView(screen: screen, image: image, mode: mode, windows: windows, hint: hint,
                                     loupe: UserDefaults.standard.bool(forKey: Pref.loupe))
            view.onFinish = { [weak self, weak view] in
                if mode == .record, let view { RecordBarModel.lastRatio = view.recording.ratioIndex }
                Self.copies = view?.copies ?? false
                Self.swaps = view?.swaps ?? false
                self?.finish($0)
            }
            if mode == .record { view.recording.onLower = { [weak self] in self?.lower($0) } }
            view.takesWindow = takesWindow
            view.allowsCopy = allowsCopy
            view.style = style
            if let p = Self.pointer { view.show(p) }
            view.onGuides = { [weak self] on in self?.views.forEach { $0.showGuides(on) } }
            view.onControl = { [weak self] f in self?.views.forEach { $0.control(f) } }
            // 카운트다운에서 돌아왔으면 고르던 비율도 되살린다.
            if mode == .record, resume { view.recording.ratioIndex = RecordBarModel.lastRatio }
            if let initial, screen.frame.contains(initial) {
                view.preset(initial.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
            }
            // 다시 고를 때 그 창이 아직 있으면 창으로 놓는다.
            if let window { view.choose(window) }
            panel.contentView = view
            panel.acceptsMouseMovedEvents = true
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        Self.link(zip(views, shots).map { (view: $0, frame: $1.0.frame) })
        let mouse = NSEvent.mouseLocation
        // 미리 놓인 영역이 있으면 그 화면이 키보드를 받는다.
        let key = panels.first { ($0.contentView as? SelectionView)?.selection.isEmpty == false }
            ?? panels.first { $0.frame.contains(mouse) } ?? panels.first
        key?.makeKey()
        key?.makeFirstResponder(key?.contentView)
        (mode == .window ? NSCursor.crosshair : .aim).push()
        if let p = panels.first(where: { $0.frame.contains(mouse) }) {
            (p.contentView as? SelectionView)?.point(at: CGPoint(x: mouse.x - p.frame.minX, y: mouse.y - p.frame.minY))
        }
        return await withCheckedContinuation { continuation = $0 }
    }

    /// 화면마다 따로인 선택 화면들이 영역 하나를 함께 쓰게 잇는다.
    static func link(_ all: [(view: SelectionView, frame: CGRect)]) {
        final class Holder { weak var view: SelectionView? }
        let places = all.map { p in (Weak(p.view), p.frame) }, holder = Holder()
        holder.view = all.first { !$0.view.selection.isEmpty }?.view
        for (view, _) in all {
            // 다른 화면에서 새로 그려도 고르던 비율을 이어 쓰고, 먼저 있던 영역은 지운다.
            view.onBegin = { [weak view] in
                guard let view else { return }
                if let last = holder.view { view.adopt(last) }
                holder.view = view
                places.compactMap(\.0.view).filter { $0 !== view }.forEach { $0.clear() }
            }
            view.onHandOver = { holder.view = $0 }
            view.neighbor = { p in places.first { $0.1.contains(p) }?.0.view }
        }
    }
    private struct Weak { weak var view: SelectionView?; init(_ v: SelectionView) { view = v } }

    private var views: [SelectionView] { panels.compactMap { $0.contentView as? SelectionView } }

    private func lower(_ down: Bool) {
        panels.forEach { $0.level = down ? .normal : .screenSaver; $0.orderFrontRegardless() }
        if !down { (panels.first { ($0.contentView as? SelectionView)?.selection.isEmpty == false } ?? panels.first)?.makeKey() }
    }
    private func finish(_ result: SelectionResult?) {
        guard let c = continuation else { return }
        continuation = nil
        NSCursor.pop()
        panels.forEach { $0.close() }
        panels = []
        FaceCam.current?.leave()
        c.resume(returning: result)
    }
}
