import AppKit
import Combine
import SwiftUI

/// 화면 하나를 덮는 선택 화면. 배경은 한 번만 올리고 움직이는 부분은 레이어로 얹어 가볍게 갱신한다.
@MainActor
final class SelectionView: NSView {
    private let screen: NSScreen
    /// 이 화면이 전체 화면 좌표에서 차지하는 자리.
    private let place: CGRect
    private let image: CGImage
    private let mode: SelectionOverlay.Mode
    private let windows: [(id: CGWindowID, frame: CGRect)]
    private let hint: String
    var onFinish: (SelectionResult?) -> Void = { _ in }
    /// 이 화면에서 새로 고르기 시작했을 때. 다른 화면의 선택을 지운다.
    var onBegin: () -> Void = {}
    /// 전체 화면 좌표의 이 점을 덮고 있는 선택 화면.
    var neighbor: (CGPoint) -> SelectionView? = { _ in nil }
    /// 끌던 영역이 다른 화면으로 넘어갔을 때.
    var onHandOver: (SelectionView) -> Void = { _ in }
    /// 끄는 동안 마우스 이벤트는 처음 누른 화면으로만 오므로, 영역을 넘겨받은 화면을 기억해 대신 움직인다.
    private weak var carrier: SelectionView?
    /// ⌘를 누르거나 뗐을 때. 키보드를 받지 않는 다른 화면에도 전한다.
    var onGuides: (Bool) -> Void = { _ in }
    /// 영역 모드에서 창을 클릭하면 그 자리를 자르지 않고 창 자체를 찍는다.
    var takesWindow = false
    /// ⌃를 누르거나 뗐을 때. 키보드를 받지 않는 다른 화면에도 전한다.
    var onControl: (NSEvent.ModifierFlags) -> Void = { _ in }
    /// ⌃를 누른 채 찍으면 파일과 카드를 만들지 않고 클립보드에만 복사한다. 단축키로 열면서 누르고 있던 ⌃는 한 번 뗄 때까지 세지 않는다.
    private(set) var copies = false
    private var controlFresh = !NSEvent.modifierFlags.contains(.control)
    /// 찍은 이미지를 받는 모드인지. 녹화, 스크롤, 텍스트를 고를 때는 상관없다.
    var allowsCopy = true
    private var canCopy: Bool { allowsCopy && (takesWindow || mode == .window || mode == .adjust) }
    func control(_ flags: NSEvent.ModifierFlags) {
        let down = flags.contains(.control)
        if !down { controlFresh = true }
        let now = down && controlFresh && canCopy
        let shift = flags.contains(.shift)
        if !shift { shiftFresh = true }
        let swap = shift && shiftFresh && style != nil
        if now != copies || swap != swaps { copies = now; swaps = swap; refresh() }
    }
    /// 창을 찍을 모양. ⇧를 누르고 있으면 이번만 바꾼다. 정해 주지 않으면 바꿀 수 없다.
    var style: WindowStyle?
    private(set) var swaps = false
    private var shiftFresh = !NSEvent.modifierFlags.contains(.shift)
    /// 지금 마우스가 올라간 창에 적용될 모양.
    private var swappedTitle: String? {
        guard swaps, anchor == nil || tiny, selection.isEmpty || tiny, hovered != nil, let style else { return nil }
        return style.swapped == .wallpaper ? "바탕화면과 함께" : "투명 배경"
    }

    private(set) var selection = CGRect.zero
    private var hovered: (id: CGWindowID, frame: CGRect)?
    private var cursor: CGPoint?
    private var anchor: CGPoint?, dragStart = CGPoint.zero, dragPoint = CGPoint.zero
    private var grabbed: AreaMath.Handle?, grabbedRect = CGRect.zero
    private var spaceHeld = false
    /// 가장자리를 맞출 때만 쓰는 긴 줄. 단축키로 열면서 누르고 있던 ⌘에는 나오지 않는다.
    private(set) var guides = false
    private var commandFresh = !NSEvent.modifierFlags.contains(.command)
    /// 빈 화면에서 누르기 시작했는지. 놓인 영역을 지우려는 클릭으로는 창을 고르지 않는다.
    private var clickable = false
    private(set) var lit: CGRect?
    let options = AdjustOptions()
    private(set) lazy var recording = RecordBarModel()
    private var beforeFull: CGRect?
    private var ratio: CGFloat? { mode == .record ? recording.ratio : options.ratio }

    private let dim = CAShapeLayer(), border = CAShapeLayer(), handles = CAShapeLayer()
    /// 밝은 화면에서도 틀이 보이게 하는 어두운 테두리.
    private let handleEdge = CAShapeLayer()
    /// 마우스가 올라간 창. 둘레보다 덜 어둡게 해서 은은하게 드러낸다.
    private let windowShade = CAShapeLayer(), windowEdge = CAShapeLayer()
    private let vertical = CALayer(), horizontal = CALayer()
    private let sizeBadge = BadgeLayer(), hintBadge = BadgeLayer()
    private let loupe: LoupeLayer?
    private(set) var bar: NSView?
    /// 선 두께까지 더한 틀의 자리.
    var handleBounds: CGRect { handles.path.map { $0.boundingBoxOfPath.insetBy(dx: -2.5, dy: -2.5) } ?? .zero }
    private(set) var popup: RecordPopupHost?
    private var changes: AnyCancellable?
    private let tip = BadgeLayer()
    var tipText: String? { tip.isHidden ? nil : tip.shown }

    init(screen: NSScreen, image: CGImage, mode: SelectionOverlay.Mode,
         windows: [(id: CGWindowID, frame: CGRect)] = [], hint: String, loupe showLoupe: Bool = true, place: CGRect? = nil) {
        self.place = place ?? screen.frame
        self.screen = screen; self.image = image; self.mode = mode
        self.windows = windows; self.hint = hint
        loupe = showLoupe && mode != .window ? LoupeLayer(image: image) : nil
        super.init(frame: CGRect(origin: .zero, size: self.place.size))
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        dim.fillColor = CGColor(gray: 0, alpha: 0.38)
        dim.fillRule = .evenOdd
        border.fillColor = nil
        border.strokeColor = CGColor(gray: 1, alpha: 1)
        border.lineWidth = 1
        handles.fillColor = nil
        handles.strokeColor = CGColor(gray: 1, alpha: 1)
        handles.lineWidth = 3
        handles.lineCap = .round
        handleEdge.fillColor = nil
        handleEdge.strokeColor = CGColor(gray: 0, alpha: 0.45)
        handleEdge.lineWidth = 5
        handleEdge.lineCap = .round
        if mode.editable { border.strokeColor = CGColor(gray: 1, alpha: 0.45) }
        handles.shadowOpacity = 0.4; handles.shadowRadius = 2; handles.shadowOffset = .zero
        for l in [vertical, horizontal] {
            l.backgroundColor = CGColor(gray: 1, alpha: 0.6)
            l.shadowOpacity = 0.6; l.shadowRadius = 1; l.shadowOffset = .zero   // 밝은 창 위에서도 보이게 한다
        }
        windowShade.fillColor = CGColor(gray: 0, alpha: 0.12)
        windowEdge.fillColor = nil
        windowEdge.strokeColor = CGColor(gray: 1, alpha: 0.75)
        windowEdge.lineWidth = 1.5
        for l in [dim, windowShade, windowEdge, border, handleEdge, handles, vertical, horizontal, sizeBadge, hintBadge, loupe].compactMap({ $0 }) {
            l.contentsScale = screen.backingScaleFactor
            layer?.addSublayer(l)
        }
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        if mode == .adjust {
            options.onRatio = { [weak self] in self?.applyRatio() }
            let host = FirstMouseHost(rootView: AdjustBar(options: options, run: { [weak self] in self?.finish($0) },
                                                          cancel: { [weak self] in self?.onFinish(nil) }))
            attach(host)
        } else if mode == .record {
            setUpRecording()
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if !mode.editable { addCursorRect(bounds, cursor: mode == .window ? .crosshair : .aim) } }

    /// 화면 안 좌표로 영역을 미리 놓는다.
    func preset(_ r: CGRect) { selection = r; refresh() }
    func clear() { selection = .zero; anchor = nil; grabbed = nil; carrier = nil; refresh() }

    /// 다른 화면에서 고르던 비율과 타이머를 이어받는다.
    func adopt(_ other: SelectionView) {
        guard other !== self else { return }
        if mode == .record {
            recording.ratioIndex = other.recording.ratioIndex
            recording.objectWillChange.send()   // 소리나 마이크처럼 함께 쓰는 설정도 다시 읽는다.
        } else {
            options.ratioIndex = other.options.ratioIndex; options.delay = other.options.delay
        }
    }

    // MARK: 화면 사이로 넘기기

    /// 옮기던 영역을 마우스가 있는 화면에 놓는다.
    private func carry(to p: CGPoint) {
        let global = CGPoint(x: p.x + place.minX, y: p.y + place.minY), holder = carrier ?? self
        let hold = CGPoint(x: (dragStart.x - grabbedRect.minX) / max(1, grabbedRect.width), y: (dragStart.y - grabbedRect.minY) / max(1, grabbedRect.height))
        var now = holder
        if let next = neighbor(global), next !== holder {
            next.adopt(holder)
            holder.release()
            carrier = next === self ? nil : next
            now = next
        }
        // 줄였다가 큰 화면으로 돌아오면 처음 크기를 되찾는다.
        now.receive(grabbedRect.size, hold: hold, at: global)
    }
    private func receive(_ size: CGSize, hold: CGPoint, at global: CGPoint) {
        let p = CGPoint(x: global.x - place.minX, y: global.y - place.minY)
        if grabbed == nil { grabbed = .move }
        hovered = nil
        cursor = p; dragPoint = p
        selection = AreaMath.carry(size, hold: hold, at: p, in: bounds)
        refresh()
    }
    /// 영역을 다른 화면에 내준다. 끌기는 계속되므로 처음 누른 화면은 잡은 상태를 지킨다.
    private func release() {
        selection = .zero; cursor = nil; hovered = nil; beforeFull = nil
        refresh()
    }
    /// 넘겨받은 화면에서 손을 뗐다. 키보드도 이쪽으로 온다.
    private func settle() {
        grabbed = nil
        window?.makeKey()
        window?.makeFirstResponder(self)
        updateCursor()
        refresh()
    }

    private func attach(_ host: NSView) {
        host.frame.size = host.fittingSize
        host.isHidden = true
        addSubview(host)
        host.layer?.zPosition = 10
        bar = host
    }
    private func applyRatio() {
        guard let ratio, !selection.isEmpty else { return }
        selection = AreaMath.fit(selection, ratio: ratio, in: bounds)
        refresh()
    }
    private func setUpRecording() {
        let m = recording
        m.onRatio = { [weak self] in self?.applyRatio() }
        m.onResize = { [weak self] w, h in
            guard let self, !selection.isEmpty else { return }
            selection = AreaMath.sized(selection, width: w.map { CGFloat($0) }, height: h.map { CGFloat($0) }, ratio: ratio, in: bounds)
            refresh()
        }
        m.onFull = { [weak self] in
            guard let self else { return }
            if selection == bounds, let r = beforeFull { selection = r } else {
                beforeFull = selection
                recording.ratioIndex = 0
                selection = bounds
            }
            refresh()
        }
        m.onTyped = { [weak self] in self?.window?.makeFirstResponder(self) }
        m.onPermission = { [weak self] in self?.onFinish(nil); KeyAccess.request() }
        attach(FirstMouseHost(rootView: RecordBar(model: m, run: { [weak self] in self?.finish($0) }, cancel: { [weak self] in self?.onFinish(nil) })))
        let host = RecordPopupHost(model: m)
        host.sizingOptions = []
        host.isHidden = true
        addSubview(host)
        host.layer?.zPosition = 11
        popup = host
        tip.contentsScale = screen.backingScaleFactor
        tip.zPosition = 12
        tip.isHidden = true
        layer?.addSublayer(tip)
        // 켜고 끈 상태가 이름표에도 바로 보이게 한다.
        changes = m.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateTip() }
    }
    /// 막대나 팝업 위에 있는지.
    private func overControls(_ p: CGPoint) -> Bool {
        guard let bar, !bar.isHidden else { return false }
        return bar.frame.contains(p) || popup?.covers(p) == true
    }
    /// 막대의 자리에 맞춰 팝업을 놓는다. 아래에 자리가 없으면 위로 띄운다.
    private func placePopup() {
        guard let bar, let popup else { return }
        let above = bar.frame.minY - 8 - RecordPopup.height < 0
        popup.isHidden = bar.isHidden
        popup.frame = CGRect(x: 0, y: above ? bar.frame.maxY + 8 : bar.frame.minY - 8 - RecordPopup.height, width: bounds.width, height: RecordPopup.height)
        recording.place(.init(x: bar.frame.minX, width: bar.frame.width, above: above))
    }
    private func updateTip() {
        guard let bar else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let hit = cursor.flatMap { c in
            recording.frames.first { $0.value.contains(CGPoint(x: c.x - bar.frame.minX, y: bar.frame.maxY - c.y)) }
        }
        guard let hit, !bar.isHidden, recording.drawer == nil else { tip.isHidden = true; return }
        tip.isHidden = false
        tip.set(recording.label(hit.key))
        tip.center(CGPoint(x: bar.frame.minX + hit.value.midX, y: recording.popupPlace.above ? bar.frame.maxY + 20 : bar.frame.minY - 20), in: bounds)
    }
    /// 화면 전체를 골랐을 때 안쪽을 끌면 옮기는 대신 새로 그린다.
    private func handle(at p: CGPoint) -> AreaMath.Handle? {
        let h = AreaMath.handle(at: p, of: selection)
        return h == .move && selection == bounds ? nil : h
    }

    // MARK: 마우스

    override func mouseMoved(with event: NSEvent) {
        control(event.modifierFlags)
        point(at: event.locationInWindow)
    }
    /// 처음 열릴 때도 마우스를 움직이기 전부터 창과 돋보기를 보여 준다.
    func point(at p: CGPoint) {
        cursor = p
        findWindow()
        updateCursor()
        refresh()
    }
    private func findWindow() {
        guard let c = cursor, mode == .window || selection.isEmpty else { hovered = nil; return }
        let global = CGPoint(x: c.x + place.minX, y: c.y + place.minY)
        hovered = windows.first { $0.frame.contains(global) }
    }
    /// 이 화면 안에 보이는 창의 자리.
    private func local(_ w: CGRect) -> CGRect { w.offsetBy(dx: -place.minX, dy: -place.minY).intersection(bounds) }
    private var tiny: Bool { selection.width < 4 || selection.height < 4 }
    override func mouseExited(with event: NSEvent) { cursor = nil; hovered = nil; refresh() }

    override func mouseDown(with event: NSEvent) {
        let p = event.locationInWindow
        control(event.modifierFlags)
        // 크기를 입력하던 중이면 입력을 끝낸다.
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        // 팝업이 열려 있으면 바깥 클릭은 팝업만 닫는다.
        if mode == .record, recording.drawer != nil { recording.drawer = nil; return }
        if mode == .window {
            mouseMoved(with: event)
            if let hovered { onFinish(.window(hovered.id, screen)) }
            return
        }
        cursor = p; dragStart = p; dragPoint = p
        if mode.editable, let h = handle(at: p) {
            if mode == .adjust, h == .move, event.clickCount == 2 { finish(.capture); return }
            grabbed = h; grabbedRect = selection
        } else {
            onBegin()
            clickable = selection.isEmpty
            anchor = p
            selection = .zero
            findWindow()
        }
        refresh()
    }
    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        if spaceHeld, let a = anchor {   // 그리는 도중 Space: 크기는 두고 위치만 옮긴다.
            let moved = AreaMath.move(selection, by: CGPoint(x: p.x - dragPoint.x, y: p.y - dragPoint.y), in: bounds)
            anchor = CGPoint(x: a.x + moved.minX - selection.minX, y: a.y + moved.minY - selection.minY)
            selection = moved
            cursor = p; dragPoint = p
            refresh()
            return
        }
        if grabbed == .move { carry(to: p); return }
        cursor = p; dragPoint = p
        track(shift: event.modifierFlags.contains(.shift))
    }
    private func track(shift: Bool) {
        let ratio = shift ? 1 : ratio
        if let a = anchor {
            selection = AreaMath.rect(from: a, to: dragPoint, ratio: ratio, in: bounds)
        } else if let h = grabbed, h != .move {
            selection = AreaMath.resize(grabbedRect, h, to: dragPoint, ratio: ratio, in: bounds)
        }
        refresh()
    }
    override func mouseUp(with event: NSEvent) {
        guard anchor != nil || grabbed != nil else { return }
        control(event.modifierFlags)
        anchor = nil; grabbed = nil
        if let to = carrier {
            carrier = nil
            cursor = nil
            refresh()
            to.settle()
            onHandOver(to)
            return
        }
        if tiny {
            selection = .zero
            if clickable, let w = hovered {
                if mode == .area, takesWindow { onFinish(.window(w.id, screen)); return }
                selection = local(w.frame)
                if let ratio, !selection.isEmpty { selection = AreaMath.fit(selection, ratio: ratio, in: bounds) }
            }
            clickable = false
        }
        findWindow()
        if mode == .area, !selection.isEmpty { finish(.capture); return }
        updateCursor()
        refresh()
    }
    override func rightMouseDown(with event: NSEvent) { onFinish(nil) }

    private func updateCursor() {
        guard mode.editable, let c = cursor else { return }
        if overControls(c) { NSCursor.arrow.set(); return }
        switch handle(at: c) {
        case nil: NSCursor.aim.set()
        case .some(.move): NSCursor.openHand.set()
        case .some(let h): h.cursor.set()
        }
    }

    // MARK: 키보드

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53 where event.isARepeat: break   // 카운트다운을 취소하느라 누르고 있던 Esc
        case 53: if mode == .record, recording.drawer != nil { recording.drawer = nil } else { onFinish(nil) }
        case 49: spaceHeld = true
        case 36, 76:
            if mode == .adjust { control(event.modifierFlags); finish(.capture) }
            if mode == .record { finish(event.modifierFlags.contains(.option) ? .recordGIF : .record) }
        case 123...126:
            guard mode.editable, !selection.isEmpty else { return }
            let n: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let d = [123: CGPoint(x: -n, y: 0), 124: CGPoint(x: n, y: 0), 125: CGPoint(x: 0, y: -n), 126: CGPoint(x: 0, y: n)][event.keyCode]!
            if event.modifierFlags.contains(.option) {   // 오른쪽 아래 모서리를 움직인다.
                let horizontal = d.x != 0
                let r = AreaMath.resize(selection, .init(x: horizontal ? 1 : 0, y: horizontal ? 0 : -1),
                                        to: CGPoint(x: selection.maxX + d.x, y: selection.minY + d.y), ratio: ratio, in: bounds)
                if r.width >= 4, r.height >= 4 { selection = r }
            } else { selection = AreaMath.move(selection, by: d, in: bounds) }
            refresh()
        default: break   // 다른 키에 경고음이 나지 않게 한다.
        }
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { spaceHeld = false } }
    func showGuides(_ on: Bool) { if on != guides { guides = on; refresh() } }
    override func flagsChanged(with event: NSEvent) {
        control(event.modifierFlags); onControl(event.modifierFlags)
        let command = event.modifierFlags.contains(.command)
        if !command { commandFresh = true }
        if mode != .window { showGuides(command && commandFresh); onGuides(guides) }
        if anchor != nil || (grabbed != nil && grabbed != .move), !spaceHeld { track(shift: event.modifierFlags.contains(.shift)) }
    }

    // MARK: 결과

    private func finish(_ action: AreaAction) {
        guard !selection.isEmpty else { return }
        let sx = CGFloat(image.width) / bounds.width, sy = CGFloat(image.height) / bounds.height
        let px = CGRect(x: selection.minX * sx, y: (bounds.height - selection.maxY) * sy,
                        width: selection.width * sx, height: selection.height * sy).integral
        guard let cropped = image.cropping(to: px) else { onFinish(nil); return }
        let area = selection.offsetBy(dx: place.minX, dy: place.minY)
        onFinish(mode.editable ? .adjusted(action, area, screen, cropped, delay: options.delay) : .area(area, screen, cropped))
    }

    // MARK: 그리기

    private func light(_ r: CGRect?) {
        guard r != lit else { return }
        lit = r
        let path = r.map { r in
            let round: CGFloat = r == bounds ? 0 : min(10, r.width / 2, r.height / 2)
            return CGPath(roundedRect: r, cornerWidth: round, cornerHeight: round, transform: nil)
        }
        windowShade.path = path; windowEdge.path = path
        guard path != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // 창을 옮겨 다닐 때 번쩍이지 않게 어두운 데서 서서히 밝힌다.
        let shade = CABasicAnimation(keyPath: "fillColor"), edge = CABasicAnimation(keyPath: "opacity")
        shade.fromValue = dim.fillColor; edge.fromValue = 0
        for (l, a) in [(windowShade, shade), (windowEdge, edge)] {
            a.duration = 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(a, forKey: "light")
        }
    }

    private func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var hole = anchor != nil && tiny ? .zero : selection
        let target = mode != .window && hole.isEmpty && (anchor == nil || clickable) ? hovered.map { local($0.frame) } : nil
        if mode == .window { hole = hovered.map { $0.frame.offsetBy(dx: -place.minX, dy: -place.minY) } ?? .zero }
        let path = CGMutablePath()
        path.addRect(bounds)
        if !hole.isEmpty { path.addRect(hole) }
        light(target)
        if let p = windowShade.path { path.addPath(p) }
        dim.path = path
        border.path = hole.isEmpty ? nil : CGPath(rect: hole.insetBy(dx: -0.5, dy: -0.5).intersection(bounds.insetBy(dx: 0.5, dy: 0.5)), transform: nil)

        let busy = anchor != nil || grabbed != nil
        if mode.editable, !hole.isEmpty {
            // 영역 바로 바깥에 그리되, 화면 끝에 붙은 쪽은 잘리지 않게 안쪽으로 당긴다.
            handles.path = AreaMarks.corners(hole.insetBy(dx: -4, dy: -4).intersection(bounds.insetBy(dx: 4, dy: 4)), bars: true)
        } else { handles.path = nil }
        handleEdge.path = handles.path

        let lines = guides && cursor != nil
        vertical.isHidden = !lines; horizontal.isHidden = !lines
        if let c = cursor {
            vertical.frame = CGRect(x: c.x, y: 0, width: 1, height: bounds.height)
            horizontal.frame = CGRect(x: 0, y: c.y, width: bounds.width, height: 1)
        }

        // 녹화 막대에는 크기가 적혀 있다.
        sizeBadge.isHidden = hole.isEmpty || (mode == .window && !copies && swappedTitle == nil) || (mode == .record && !busy)
        if !sizeBadge.isHidden {
            sizeBadge.set("\(Int(hole.width)) × \(Int(hole.height))" + (swappedTitle.map { "  ·  \($0)" } ?? "") + (copies ? "  ·  클립보드에만 복사" : ""))
            // 조절 모드에서는 아래쪽에 도구 막대가 오므로 크기는 위에 둔다.
            let below = mode == .area
            var y = below ? hole.minY - 22 : hole.maxY + 22
            if y < 16 || y > bounds.height - 16 { y = below ? hole.minY + 22 : hole.maxY - 22 }
            sizeBadge.center(CGPoint(x: hole.midX, y: y), in: bounds)
        }
        hintBadge.isHidden = !hole.isEmpty
        if !hintBadge.isHidden {
            hintBadge.set(copies ? "찍으면 클립보드에만 복사됩니다" : hint + (canCopy ? "  ·  ⌃ 복사만" : "") + (mode == .window ? style.map { "  ·  ⇧ " + ($0.swapped == .wallpaper ? "바탕화면과 함께" : "투명 배경") } ?? "" : "") + "  ·  Esc 취소")
            hintBadge.center(CGPoint(x: bounds.midX, y: bounds.height - 80), in: bounds)
        }

        if mode == .record { recording.show(hole, full: hole == bounds) }
        if let bar {
            let hide = hole.isEmpty || busy
            if mode == .record, hide, recording.drawer != nil { recording.drawer = nil }
            if bar.isHidden, !hide {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.duration = 0.16
                bar.layer?.add(fade, forKey: "appear")
            }
            bar.isHidden = hide
            var y = hole.minY - bar.frame.height - 14
            if y < 8 { y = hole.maxY + 40 }
            if y + bar.frame.height > bounds.height - 8 { y = hole.minY + 16 }
            bar.setFrameOrigin(CGPoint(x: min(max(hole.midX - bar.frame.width / 2, 8), bounds.width - bar.frame.width - 8), y: max(8, y)))
            if mode == .record { placePopup(); updateTip() }
        }
        if let loupe {
            let aiming = cursor.map { c in
                busy ? grabbed != .move : (handle(at: c) != .move && !overControls(c))
            } ?? false
            loupe.isHidden = !aiming
            if aiming, let c = cursor { loupe.look(at: c, in: bounds) }
        }
    }
}

/// 글자가 들어간 어두운 이름표.
private final class BadgeLayer: CALayer {
    private let text = CATextLayer()
    private(set) var shown = ""
    override init() {
        super.init()
        backgroundColor = CGColor(gray: 0, alpha: 0.78)
        cornerRadius = 6
        addSublayer(text)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ s: String) {
        guard s != shown else { return }
        shown = s
        let a = NSAttributedString(string: s, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white])
        let size = a.size()
        text.string = a
        text.contentsScale = contentsScale
        bounds.size = CGSize(width: ceil(size.width) + 18, height: ceil(size.height) + 10)
        text.frame = CGRect(x: 9, y: 5, width: ceil(size.width) + 1, height: ceil(size.height))
    }
    func center(_ p: CGPoint, in area: CGRect) {
        let w = bounds.width, h = bounds.height
        frame = CGRect(x: min(max(p.x - w / 2, 4), area.width - w - 4).rounded(), y: (p.y - h / 2).rounded(), width: w, height: h)
    }
}

/// 커서 주변 화소를 확대하고 좌표와 색을 보여 준다.
final class LoupeLayer: CALayer {
    private(set) var color = ""
    private let image: CGImage, picture = CALayer(), mark = CALayer(), badge = BadgeLayer()
    private let count = 11, cell: CGFloat = 8
    private var half: Int { count / 2 }
    private let ctx: CGContext

    init(image: CGImage) {
        self.image = image
        ctx = CGContext(data: nil, width: 11, height: 11, bitsPerComponent: 8, bytesPerRow: 44, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        super.init()
        let side = CGFloat(count) * cell
        bounds.size = CGSize(width: side, height: side + 32)
        picture.frame = CGRect(x: 0, y: 32, width: side, height: side)
        picture.magnificationFilter = .nearest
        picture.cornerRadius = 12
        picture.masksToBounds = true
        picture.borderWidth = 1.5
        picture.borderColor = CGColor(gray: 1, alpha: 0.95)
        mark.frame = CGRect(x: CGFloat(half) * cell - 1, y: 32 + CGFloat(half) * cell - 1, width: cell + 2, height: cell + 2)
        mark.borderWidth = 1.5
        mark.borderColor = CGColor(srgbRed: 1, green: 0.25, blue: 0.4, alpha: 1)
        shadowOpacity = 0.35; shadowRadius = 6; shadowOffset = .zero
        [picture, mark, badge].forEach(addSublayer)
    }
    override init(layer: Any) { let l = layer as! LoupeLayer; image = l.image; ctx = l.ctx; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func look(at c: CGPoint, in area: CGRect) {
        let px = min(image.width - 1, max(0, Int(c.x * CGFloat(image.width) / area.width)))
        let py = min(image.height - 1, max(0, Int((area.height - c.y) * CGFloat(image.height) / area.height)))
        let want = CGRect(x: px - half, y: py - half, width: count, height: count)
        let piece = want.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: count, height: count))
        ctx.interpolationQuality = .none
        if let part = image.cropping(to: piece) {
            ctx.draw(part, in: CGRect(x: piece.minX - want.minX, y: want.maxY - piece.maxY, width: piece.width, height: piece.height))
        }
        picture.contents = ctx.makeImage()
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self) + half * count * 4 + half * 4
        badge.contentsScale = contentsScale
        color = String(format: "#%02X%02X%02X", p[0], p[1], p[2])
        badge.set("\(Int(c.x)), \(Int(area.height - c.y))  \(color)")
        badge.position = CGPoint(x: bounds.midX, y: 14)
        // 십자 끝에 거의 붙인다. 이름표가 그림보다 넓어서 화면 끝에서는 이름표 너비로 따진다.
        let near: CGFloat = 16, extra = max(0, (badge.bounds.width - bounds.width) / 2)
        var o = CGPoint(x: c.x + near, y: c.y - near - bounds.height)
        if o.x + bounds.width + extra > area.width - 8 { o.x = c.x - near - bounds.width }
        if o.y < 8 { o.y = c.y + near }
        o.x = max(o.x, extra + 4)
        frame = CGRect(origin: o, size: bounds.size)
    }
}

final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AdjustOptions: ObservableObject {
    @Published var ratioIndex = 0 { didSet { onRatio() } }
    @Published var delay = 0
    var onRatio: () -> Void = {}
    var ratio: CGFloat? { AreaMath.ratios[ratioIndex].value }
}

/// 조절 모드에서 선택 영역 아래에 붙는 도구 막대.
private struct AdjustBar: View {
    @ObservedObject var options: AdjustOptions
    let run: (AreaAction) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                HStack(spacing: 3) {
                    Image(systemName: "aspectratio").foregroundStyle(.secondary).accessibilityHidden(true)
                    ForEach(AreaMath.ratios.indices, id: \.self) { i in
                        chip(AreaMath.ratios[i].name, options.ratioIndex == i) { options.ratioIndex = i }
                    }
                }
                HStack(spacing: 3) {
                    Image(systemName: "timer").foregroundStyle(.secondary).accessibilityHidden(true)
                    ForEach([0, 3, 5, 10], id: \.self) { s in
                        chip(s == 0 ? "바로" : "\(s)초", options.delay == s) { options.delay = s }
                    }
                }
            }
            HStack(spacing: 8) {
                button("캡처", "camera.fill", true) { run(.capture) }
                button("녹화", "record.circle") { run(.record) }
                button("스크롤", "arrow.up.and.down.square") { run(.scroll) }
                button("텍스트", "text.viewfinder") { run(.text) }
                button("취소", "xmark", action: cancel)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(12)
        .fixedSize()
        .modifier(FloatingSurface(radius: 16, shadow: false))
    }
    private func chip(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).padding(.horizontal, 7).padding(.vertical, 4)
                .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func button(_ title: String, _ symbol: String, _ main: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).padding(.horizontal, 10).padding(.vertical, 7)
                .background(main ? Color.accentColor : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// 타이머 숫자. Esc를 누르거나, 숫자를 클릭하거나, 단축키를 다시 누르면 취소한다.
@MainActor
enum Countdown {
    private static var task: Task<Bool, Never>?
    static func cancel() -> Bool {
        guard let task else { return false }
        task.cancel()
        return true
    }
    /// marks를 주면 끝난 뒤에도 남겨 두어 이어지는 녹화가 그대로 쓴다.
    static func run(_ seconds: Int, over rect: CGRect, marks given: AreaMarks? = nil) async -> Bool {
        let t = Task { @MainActor in
            let marks = given ?? AreaMarks(rect)
            let model = CountdownModel()
            model.escape = HotKeys.shared.holdEscape { _ = cancel() }
            let host = FirstMouseHost(rootView: CountdownBadge(model: model) { task?.cancel() })
            let p = KeyPanel.overlay(frame: CGRect(x: rect.midX - 60, y: rect.midY - 80, width: 120, height: 128), level: .statusBar)
            p.contentView = host
            p.orderFrontRegardless()
            defer { HotKeys.shared.releaseEscape(); if given == nil { marks.close() }; p.close() }
            for n in stride(from: seconds, to: 0, by: -1) {
                model.left = n
                do { try await Task.sleep(for: .seconds(1)) } catch { return false }
            }
            return true
        }
        task = t
        defer { task = nil }
        return await t.value
    }
}
@MainActor private final class CountdownModel: ObservableObject { @Published var left = 0; var escape = false }
private struct CountdownBadge: View {
    @ObservedObject var model: CountdownModel
    let cancel: () -> Void
    var body: some View {
        Button(action: cancel) {
            VStack(spacing: 8) {
                Text("\(model.left)").font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true)).animation(.snappy, value: model.left)
                    .foregroundStyle(.white).frame(width: 96, height: 96).background(.black.opacity(0.7), in: Circle())
                if model.escape {
                    Text("Esc 취소").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 9).frame(height: 22).background(.black.opacity(0.7), in: Capsule())
                }
            }.frame(maxHeight: .infinity, alignment: .top)
        }.buttonStyle(.plain).accessibilityLabel("\(model.left)초 남음, 누르면 취소")
    }
}
