import AppKit

/// 옆 패널이 열려 있는 동안 그 내용이 다 보이도록 창을 높이고, 닫으면 되돌린다. 그사이 사용자가 크기를 바꿨으면 그대로 둔다.
@MainActor
final class PanelRoom {
    weak var window: NSWindow?
    weak var canvas: CanvasView?
    /// 패널이 열리면 옆으로도 이만큼 넓힌다. 영상처럼 줄어들면 보기 어려운 것에 쓴다.
    var wider: CGFloat = 0
    private var before: CGRect?, target: CGRect?
    private var open = false
    /// 사람이 아니라 패널이 창을 바꾸고 있다.
    private(set) var moving = false
    /// 열린 패널에 내준 폭. 창 크기를 기억할 때 뺀다.
    var lent: CGFloat { open ? wider : 0 }
    private var link: Frames?, goal: CGRect?, now = CGRect.zero
    /// 움직인 시각과 걸린 시간. 점검에서 끊김을 잰다.
    private(set) var steps: [(at: Double, cost: Double)] = []

    /// 위쪽을 고정한 채 아래로 늘리고, 화면 아래에 닿으면 그만큼 위로 올린다. 이미 넉넉하면 nil.
    /// 옆으로는 오른쪽으로 넓히고, 화면 끝에 닿으면 왼쪽으로 옮긴다.
    nonisolated static func grown(_ frame: CGRect, to height: CGFloat, width: CGFloat? = nil, in visible: CGRect) -> CGRect? {
        let area = visible.insetBy(dx: 0, dy: 8), h = max(frame.height, min(height.rounded(.up), area.height)), w = max(frame.width, min(width ?? 0, area.width))
        guard h > frame.height + 1 || w > frame.width + 1 else { return nil }
        let top = min(frame.maxY, area.maxY), x = w > frame.width + 1 ? max(area.minX, min(frame.minX, area.maxX - w)) : frame.minX
        return h > frame.height + 1 ? CGRect(x: x, y: max(area.minY, top - h), width: w, height: h) : CGRect(x: x, y: frame.minY, width: w, height: h)
    }

    /// 창 내용이 이 높이여야 패널이 다 보인다.
    func fit(content height: CGFloat) {
        // 배치 도중에 창 크기를 바꾸지 않는다.
        DispatchQueue.main.async { [self] in
            guard let window, !window.styleMask.contains(.fullScreen), let visible = window.screen?.visibleFrame else { return }
            if open { guard untouched else { return } } else { open = true; before = nil; target = nil }
            let now = target ?? window.frame, need = height + window.frame.height - (window.contentView?.frame.height ?? window.frame.height)
            guard let next = Self.grown(CGRect(origin: goal != nil ? now.origin : window.frame.origin, size: now.size), to: need, width: wider > 0 ? (before ?? window.frame).width + wider : nil, in: visible) else { return }
            if before == nil { before = window.frame }
            target = next
            move(window, to: next, panel: PanelSize.width)
        }
    }
    func restore() {
        DispatchQueue.main.async { [self] in
            defer { open = false; before = nil; target = nil }
            guard let window, let shut, !window.styleMask.contains(.fullScreen) else { return }
            move(window, to: shut, panel: 0)
        }
    }
    /// 패널이 넓혔다면 접었을 때의 자리.
    private var shut: CGRect? {
        guard open, untouched, let window, let before, let target else { return nil }
        let here = goal != nil || window.frame.origin == target.origin
        return here ? before : CGRect(x: window.frame.minX, y: window.frame.maxY - before.height, width: before.width, height: before.height)
    }
    /// 패널에 내준 것을 뺀 창의 자리.
    var own: CGRect? { shut ?? window.map { CGRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width - lent, height: $0.frame.height) } }
    private var untouched: Bool {
        guard let window, let target else { return true }
        return goal != nil || (abs(window.frame.width - target.width) < 1 && abs(window.frame.height - target.height) < 1)
    }
    private func move(_ window: NSWindow, to frame: CGRect, panel: CGFloat) {
        guard window.isVisible, let view = window.contentView, !Motion.still else { moving = true; window.setFrame(frame, display: true); moving = false; return }
        let inside = view.frame.size
        canvas?.future = CGSize(width: inside.width + frame.width - window.frame.width - panel, height: inside.height + frame.height - window.frame.height - 47)
        goal = frame; now = window.frame
        steps = []
        if link == nil {
            link = Frames(view) { [weak self] in self?.tick($0) }
        }
    }
    /// 캔버스의 이미지와 같은 빠르기로 다가간다.
    private func tick(_ step: Frames.Step) {
        guard let window, let goal else { stop(); return }
        let f = 1 - exp(-CGFloat(min(0.05, max(0.004, step.long))) * 17)
        func near(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.7 ? b : a + (b - a) * f }
        let top = near(now.maxY, goal.maxY), h = near(now.height, goal.height)
        now = CGRect(x: near(now.minX, goal.minX), y: top - h, width: near(now.width, goal.width), height: h)
        let done = abs(now.height - goal.height) < 0.01 && abs(top - goal.maxY) < 0.01 && abs(now.minX - goal.minX) < 0.01 && abs(now.width - goal.width) < 0.01
        let began = CACurrentMediaTime()
        moving = true; window.setFrame(done ? goal : CGRect(x: now.minX.rounded(), y: (top - h).rounded(), width: now.width.rounded(), height: h.rounded()), display: false); moving = false
        steps.append((began, CACurrentMediaTime() - began))
        if done { stop() }
    }
    private func stop() {
        link?.invalidate(); link = nil; goal = nil
        // 옆 패널이 자리를 다 잡은 뒤에 놓아준다.
        Moment.after(0.15) { [weak self] in if self?.goal == nil { self?.canvas?.future = nil } }
    }
}
