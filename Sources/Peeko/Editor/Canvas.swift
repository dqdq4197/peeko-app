import AppKit
import SwiftUI

struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ view: CanvasView, context: Context) { view.refresh() }
}

/// 그림을 보여 주고 마우스와 자판을 받는 면.
@MainActor
final class CanvasView: NSView, NSTextViewDelegate {
    let editor: Editor
    private var draft: Mark?
    /// 붓펜의 빠르기를 잴 마지막 점의 때.
    private var inked = 0.0
    /// 긋다가 머문 자리와 그때 할 일.
    private var pause: (at: CGPoint, work: DispatchWorkItem)?
    /// 머물러서 반듯해진 모양과, 그은 그대로의 표시, 그때의 손 자리.
    private var neat: (found: Neat, drawn: Mark, from: CGPoint, moved: Bool)?
    /// 그은 선이 반듯한 모양으로 옮겨 가는 중. 손을 떼도 끝까지 간다.
    private var morph: (drawn: Mark, found: Neat, time: Double)?
    private var morphing: Frames?
    private var lastPoint: CGPoint?
    private(set) var field: TextEntry?
    private var textOrigin = CGPoint.zero
    /// 새 글을 놓으며 끌어서 정한 폭. 0이면 글에 맞춘다.
    private var textWrap: CGFloat = 0
    /// 새 글을 놓은 자리. 손을 떼기 전에 끌면 폭이 된다.
    private var textFrom: CGPoint?
    private var editing: UUID?
    /// 이미지 속 글을 고치기 시작할 때의 표시. 바꾼 것 없이 마치면 처음부터 없던 일로 한다.
    private var seed: Mark?
    /// 고칠 수 있는 글 위에 있을 때 그 자리.
    private(set) var readable: CGRect? { didSet { if readable != oldValue { placeHint() } } }
    let editHint = EditHint()
    /// 마지막으로 가리킨 창 속 자리. 멈춘 채 ⌥를 눌러도 바로 알아본다.
    private var pointed: CGPoint?
    /// 글자를 찾는 동안 누른 곳. 찾으면 이어서 연다.
    private var awaited: CGPoint?
    private var grabbed: Int?
    /// 옮기기 시작할 때의 표시. 붙었다가도 다시 떨어질 수 있도록 항상 여기서부터 계산한다.
    private var moving: Mark?
    /// ⌥를 누르고 끌기 시작하면 원래 표시는 두고 사본을 옮긴다.
    private var cloning = false
    /// 글의 모서리를 끌기 시작할 때의 글. 항상 여기서부터 계산해 접힌 폭이 조금씩 어긋나지 않게 한다.
    private var sizing: Mark?
    /// 표시를 옮기거나 크기를 바꾸는 중인지. 텍스트 도구에서도 쓴 글은 바로 잡힌다.
    private var arranging: Bool { editor.tool == .select || editor.tool != .crop && (moving != nil || grabbed != nil) }
    /// 끌기 시작할 때 꼬리 손잡이가 있던 자리.
    private var pulling = CGPoint.zero
    /// 몸통만 옮길 때 그대로 둘 꼬리 끝. 꼬리를 잡았으면 비어 있고 통째로 옮긴다.
    private var pinned: CGPoint?
    /// 클릭만 했는데 손떨림으로 옆 표시에 끌려가지 않게, 조금 끌어야 옮기기 시작한다.
    private var pulled = false
    private(set) var guides = Snap.Guides()
    private var hovered: UUID?
    private var cropGrab: (handle: AreaMath.Handle?, rect: CGRect, from: CGPoint)?
    private var spaceHeld = false
    let dropHint = DropHint()
    /// 붙여넣을 것을 읽는 곳. 점검에서는 따로 만든 것을 쓴다.
    var board = NSPasteboard.general
    /// 오른쪽 클릭 메뉴의 복사
    var copyAll: () -> Void = {}
    /// ⇧⌘S
    var saveProject: () -> Void = {}
    /// 이미지를 옮기는 동안의 위치. 종이가 넓어져도 화면이 따라 움직이지 않게 하고, 놓으면 새 종이에 맞춘다.
    private var heldCamera: Camera?
    private var panFrom: CGPoint?

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        clipsToBounds = true
        registerForDraggedTypes(Self.dropTypes)
        addSubview(dropHint); addSubview(editHint)
        watchPopups()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resignFirstResponder() -> Bool { spaceHeld = false; if editor.comparing { editor.comparing = false }; return super.resignFirstResponder() }

    // MARK: 보는 위치와 배율

    struct Camera: Equatable {
        var k: CGFloat
        /// 화면 가운데에 오는 이미지 좌표.
        var center: CGPoint
    }
    /// 직접 정한 위치. nil이면 창에 맞춘다.
    private var chosen: Camera?
    /// 움직이는 동안 화면에 보이는 위치. 멈춰 있으면 nil.
    private var shown: Camera?
    private var rest = Camera(k: 1, center: .zero)
    private var link: Frames?
    private var pinching = false

    private var visibleDrawing: Drawing {
        var d = editor.drawing
        if editor.tool == .crop { d.crop = nil; d.backdrop = nil }
        switch editor.trial {
        case .tone(let t): d.tone = t
        case .stage(let s): d.stage = s
        case nil: break
        }
        if editor.comparing { d.tone = Tone() }
        return d
    }
    private var out: CGRect { (place ?? held)?.out ?? editor.renderer.outputRect(visibleDrawing) }
    /// 표시를 끄는 동안 붙잡아 둔 자리. 표시를 따라 화면이 흔들리지 않게 놓을 때 한 번만 맞춘다.
    private var held: Layout?
    /// 배경 설정이 바뀌는 동안 화면에 보이는 자리. 멈춰 있으면 nil.
    private var place: Layout?
    private var restPlace: Layout?, restContent = CGRect.zero, restStage = Stage()
    /// 겹치며 사라지는 이전 배경과 남은 정도.
    private var fading: (stage: Stage, left: CGFloat)?
    /// 돌리고 뒤집는 움직임과, 그 바로 전에 보이던 그림.
    private(set) var spin: Spin?
    /// 느낌을 고르거나 되돌릴 때 빛과 색이 서서히 바뀌는 중의 처음 값과 남은 정도.
    private var melt: (tone: Tone, left: CGFloat)?, restTone: Tone?, compared = false
    private var tuned: DispatchWorkItem?
    /// 단추나 실행 취소로 기울기가 바뀔 때 천천히 도는 중의 처음 모습과 남은 정도.
    private(set) var lean: (from: Drawing, frame: CGRect?, left: CGFloat)?
    /// 지금 화면에 보이는, 기울기가 바뀌는 중의 그림.
    private func leaning(_ d: Drawing) -> Drawing {
        guard let lean else { return d }
        var d = d
        let mid = lean.from.leaned(to: d.tilt + (lean.from.tilt - d.tilt) * lean.left, editor.renderer)
        d.marks = mid.marks; d.tilt = mid.tilt
        return d
    }
    private var frameLast: CGRect?
    private var frameShown: CGRect? {
        guard let to = editor.cropDraft, let lean, let from = lean.frame else { return editor.cropDraft }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { b + (a - b) * lean.left }
        return CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY), width: mix(from.width, to.width), height: mix(from.height, to.height))
    }
    private var restDrawing: Drawing?, restCrop: CGRect?
    /// 이 그림을 이 위치에서 본 화면 한 장. 바탕은 비워 둔다.
    private func shot(_ d: Drawing, _ c: Camera, crop: CGRect?) -> CGImage? {
        let s = window?.backingScaleFactor ?? 2, t = transform(c)
        guard let ctx = Renderer.bitmap(Int(bounds.width * s), Int(bounds.height * s)) else { return nil }
        ctx.scaleBy(x: s, y: s)
        ctx.interpolationQuality = .high
        ctx.saveGState()
        ctx.concatenate(t)
        editor.renderer.draw(d, in: ctx)
        if crop == nil { Renderer.paintOutside(d.marks, of: editor.renderer.outputRect(d), in: ctx) }
        ctx.restoreGState()
        if let crop { drawCrop(crop.applying(t), whole: editor.renderer.paper(d).applying(t), in: ctx) }
        return ctx.makeImage()
    }
    /// 자르는 동안에는 수평을 맞추는 막대가 한 줄 더 있다.
    private var foot: CGFloat { editor.tool == .crop ? 122 : 74 }
    /// 이미지를 놓는 자리. 아래쪽은 떠 있는 막대에 가리지 않게 비운다.
    private var area: CGRect {
        CGRect(x: 24, y: foot, width: max(1, bounds.width - 48), height: max(1, bounds.height - foot - 24))
    }
    /// 창과 옆 패널이 함께 움직이는 동안의 마지막 크기. 배율을 처음부터 여기에 맞춰 이미지가 부풀었다 줄지 않게 한다.
    var future: CGSize? { didSet { if future != oldValue { sync(animated: true) } } }
    private var fit: Camera {
        let o = out, room = future.map { CGSize(width: max(1, $0.width - 48), height: max(1, $0.height - foot - 24)) } ?? area.size
        return Camera(k: max(0.01, min(room.width / o.width, room.height / o.height, 2 / editor.scale)), center: CGPoint(x: o.midX, y: o.midY))
    }
    private var goal: Camera { heldCamera ?? chosen.map(clamped) ?? fit }
    /// 이미지 좌표 → 뷰 좌표
    var transform: CGAffineTransform { transform(shown ?? goal) }
    /// 이미지가 화면에서 차지하는 자리.
    var screenFrame: CGRect { window.map { $0.convertToScreen(convert(out.applying(transform).intersection(bounds), to: nil)) } ?? .zero }
    private func transform(_ c: Camera) -> CGAffineTransform {
        CGAffineTransform(translationX: area.midX - c.center.x * c.k, y: area.midY - c.center.y * c.k).scaledBy(x: c.k, y: c.k)
    }
    /// 이미지가 화면 밖으로 사라지지 않게 한다.
    private func clamped(_ c: Camera) -> Camera {
        func keep(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat, _ half: CGFloat) -> CGFloat {
            high - low <= half * 2 ? (low + high) / 2 : min(max(v, low + half), high - half)
        }
        let o = out
        return Camera(k: c.k, center: CGPoint(x: keep(c.center.x, o.minX, o.maxX, area.width / 2 / c.k),
                                              y: keep(c.center.y, o.minY, o.maxY, area.height / 2 / c.k)))
    }

    var isFitted: Bool { chosen == nil }
    var isMoving: Bool { spin != nil || lean != nil || shown != nil || place != nil || fading != nil || melt != nil }
    /// 100%는 캡처한 화면과 같은 크기다. at은 제자리에 머물 뷰 좌표.
    func zoom(to percent: CGFloat, at p: CGPoint? = nil, animated: Bool = true) {
        let f = fit, low = min(f.k, 1 / editor.scale), high = max(f.k, 8 / editor.scale)
        let k = min(high, max(low, percent / 100 / editor.scale))
        let v = p ?? CGPoint(x: area.midX, y: area.midY), i = v.applying(transform.inverted())
        chosen = abs(k / f.k - 1) < 0.01 ? nil : clamped(Camera(k: k, center: CGPoint(x: i.x - (v.x - area.midX) / k, y: i.y - (v.y - area.midY) / k)))
        sync(animated: animated)
    }
    func zoomToFit() { chosen = nil; sync(animated: true) }
    private static let steps: [CGFloat] = [10, 25, 50, 75, 100, 150, 200, 300, 400, 600, 800]
    func zoomStep(_ direction: Int) {
        let now = goal.k * editor.scale * 100
        if let next = direction > 0 ? Self.steps.first(where: { $0 > now * 1.02 }) : Self.steps.last(where: { $0 < now * 0.98 }) { zoom(to: next) }
    }

    /// 도구나 그림이 바뀐 뒤 부른다. 자르기나 배경으로 보이는 범위가 바뀌면 그쪽으로 부드럽게 옮겨 간다.
    func refresh() {
        sync(animated: true)
        styleField()
        if editor.tool != .text || editor.privacy != nil || field != nil && editing != nil { readable = nil }
        if let p = awaited, editor.textLines != nil {
            awaited = nil
            DispatchQueue.main.async { [weak self] in if let self, self.editor.tool == .text, self.field?.string.isEmpty ?? true { self.rewrite(at: p) } }
        }
        needsDisplay = true
    }
    override func layout() { super.layout(); sync(animated: !inLiveResize) }
    /// 옆 패널이 열리고 닫힐 때 이미지가 튀지 않게, 보이던 자리에서 이어서 움직인다.
    override func setFrameSize(_ size: NSSize) {
        let before = transform, tall = bounds.height, had = bounds.width > 1 && window?.isVisible == true && !inLiveResize
        super.setFrameSize(size)
        guard had else { return }
        spin = nil
        // 창은 위쪽을 고정한 채 늘고 준다. 이미지도 위쪽에서 잰 자리를 지킨다.
        let kept = before.concatenating(CGAffineTransform(translationX: 0, y: size.height - tall))
        shown = Camera(k: before.a, center: CGPoint(x: area.midX, y: area.midY).applying(kept.inverted()))
    }

    private func sync(animated: Bool) {
        let smooth = animated && window?.isVisible == true && !Motion.still
        let d = visibleDrawing, target = held ?? editor.renderer.layout(d), content = editor.renderer.contentRect(d)
        let turned = restDrawing.flatMap { $0.turn == d.turn ? nil : $0 }
        if let turned {   // 확대해서 보던 곳도 이미지를 따라 돈다.
            let t = turned.turn.toward(d.turn).transform(editor.renderer.full(turned).size)
            if var c = chosen { c.center = c.center.applying(t); chosen = c }
            place = nil; fading = nil; shown = nil; spin = nil; lean = nil
        } else if smooth, let old = restPlace {
            // 같은 이미지에서 배경만 바뀌면 판과 배경이 함께 움직이고, 자르기처럼 보는 범위가 바뀌면 화면이 다가간다.
            if target != old { place = content == restContent ? place ?? old : nil }
            if !d.stage.sameFill(restStage), content == restContent || d.backdrop != nil { fading = (restStage, 1) }
        } else { place = nil; fading = nil }
        restPlace = target; restContent = content; restStage = d.stage
        if let was = restTone, was != d.tone {
            // 막대를 끌 때와 원본과 견줄 때는 바로, 그 밖에는 서서히 바뀐다.
            melt = smooth && !editor.slides && !editor.comparing && !compared && turned == nil ? (melt.map { $0.tone.mix(was, 1 - $0.left) } ?? was, 1) : nil
            editor.renderer.tuning = true
            settleTone()
        }
        restTone = d.tone; compared = editor.comparing

        if let was = restDrawing, was.turn == d.turn, was.tilt != d.tilt {
            // 다이얼은 손을 바로 따라가고, 단추와 실행 취소는 천천히 돈다.
            let now = leaning(was)
            lean = smooth && !editor.leans && abs(now.tilt - d.tilt) > 0.6 ? (now, frameLast ?? restCrop, 1) : nil
        }
        let before = rest
        rest = goal
        if let turned {
            let by = turned.turn.toward(d.turn), same = turned.stage == d.stage && editor.renderer.contentRect(turned).applying(by.transform(editor.renderer.full(turned).size)) == content
            if smooth, same, !by.mirrored || !by.swaps, let a = shot(turned, before, crop: restCrop), let b = shot(d, rest, crop: editor.cropDraft) {
                spin = Spin(old: a, new: b, by: by, zoom: rest.k / before.k)
            }
        } else if !smooth { shown = nil } else if rest != before, place == nil { shown = shown ?? before }
        if !isMoving { stop() } else if link == nil {
            link = Frames(self) { [weak self] in self?.tick($0) }
        }
        restDrawing = d; restCrop = editor.cropDraft
        if rest != before || isMoving { readable = nil; placeField(); needsDisplay = true }
        report()
        prepareScreen()
    }
    /// 보정이 멈추면 원본 크기로 또렷하게 다시 그린다.
    private func settleTone() {
        tuned?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isMoving { self.settleTone(); return }
            let d = self.visibleDrawing
            self.editor.renderer.prepareTone(d) { [weak self] in
                // 만드는 사이에 또 바뀌었으면 그쪽에서 이어받는다.
                guard let self, self.visibleDrawing.tone == d.tone else { return }
                self.editor.renderer.tuning = false
                self.needsDisplay = true
            }
        }
        tuned = w
        Moment.after(0.15, w)
    }
    private func prepareScreen() {
        guard !isMoving, !pinching, heldCamera == nil, let window else { return }
        editor.renderer.prepareScreen(editor.drawing, scale: rest.k * window.backingScaleFactor, space: window.colorSpace?.cgColorSpace)
    }
    private func report() {
        let percent = Int((rest.k * editor.scale * 100).rounded())
        // 화면을 갱신하는 도중에 상태를 바꾸지 않는다.
        if percent != editor.zoom { DispatchQueue.main.async { [editor] in if editor.zoom != percent { editor.zoom = percent } } }
    }
    private func stop() { link?.invalidate(); link = nil }
    private func tick(_ step: Frames.Step) {
        let f = 1 - exp(-CGFloat(min(0.05, max(0.004, step.long))) * 17)
        if let p = place, let t = restPlace {
            let next = p.toward(t, f)
            place = next.near(t, 0.3 / rest.k) ? nil : next
            rest = goal
            report()
        }
        if spin != nil { spin!.time += CGFloat(min(0.05, max(0.004, step.long))); if spin!.done { spin = nil } }
        if let l = lean { lean = l.left < 0.01 ? nil : (l.from, l.frame, l.left * (1 - f)) }
        if let m = melt { melt = m.left < 0.02 ? nil : (m.tone, m.left * (1 - f)) }
        if let old = fading { fading = old.left < 0.02 ? nil : (old.stage, old.left * (1 - f)) }
        if var c = shown {
            c.k *= pow(rest.k / c.k, f)
            c.center.x += (rest.center.x - c.center.x) * f
            c.center.y += (rest.center.y - c.center.y) * f
            let done = abs(log(rest.k / c.k)) < 0.001 && hypot(rest.center.x - c.center.x, rest.center.y - c.center.y) * c.k < 0.3
            shown = done ? nil : c
        }
        if !isMoving { stop(); prepareScreen() }
        placeField()
        needsDisplay = true
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stop(); spin = nil; shown = nil; place = nil; fading = nil; melt = nil; lean = nil }
    }

    override func magnify(with event: NSEvent) {
        pinching = event.phase != .ended && event.phase != .cancelled
        zoom(to: (shown ?? goal).k * editor.scale * 100 * (1 + event.magnification), at: convert(event.locationInWindow, from: nil), animated: false)
        needsDisplay = true
    }
    override func smartMagnify(with event: NSEvent) {
        if isFitted { zoom(to: max(100, fit.k * editor.scale * 200), at: convert(event.locationInWindow, from: nil)) } else { zoomToFit() }
    }
    override func scrollWheel(with event: NSEvent) {
        let fine = event.hasPreciseScrollingDeltas
        if event.modifierFlags.contains(.command) {
            zoom(to: goal.k * editor.scale * 100 * exp(event.scrollingDeltaY * (fine ? 0.01 : 0.1)), at: convert(event.locationInWindow, from: nil), animated: !fine)
        } else {
            let speed: CGFloat = fine ? 1 : 12
            pan(event.scrollingDeltaX * speed, -event.scrollingDeltaY * speed)
        }
    }
    /// 이미지를 화면에서 이만큼 옮긴다. 창에 맞춘 상태에서는 옮길 곳이 없다.
    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        guard var c = chosen else { return }
        c.center.x -= dx / c.k
        c.center.y -= dy / c.k
        chosen = clamped(c)
        sync(animated: false)
    }

    // MARK: 그리기

    /// 점검에서 세는 그린 횟수.
    private(set) var drawn = 0
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawn += 1
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        if let spin { spin.draw(in: ctx, bounds, around: CGPoint(x: area.midX, y: area.midY)); return }
        let t = transform, k = t.a
        ctx.saveGState()
        ctx.concatenate(t)
        // 크게 확대하면 화소가 또렷하게, 움직이는 동안에는 빠르게 그린다.
        let pixels = k * (window?.backingScaleFactor ?? 2)
        ctx.interpolationQuality = pixels >= 3 ? .none : isMoving || pinching ? .low : .high
        var d = visibleDrawing
        d = leaning(d)
        // 도는 동안에는 화면 크기의 사본과 빠른 셈을 쓴다.
        let live = editor.renderer.live, turning = lean != nil || editor.leans
        if turning { editor.renderer.live = true; editor.renderer.leaning = true; editor.renderer.screenSpace = window?.colorSpace?.cgColorSpace }
        defer { if turning { editor.renderer.live = live; editor.renderer.leaning = false } }
        if let melt { d.tone = melt.tone.mix(d.tone, 1 - melt.left) }
        if let draft { d.marks.append(draft) }
        if let morph, let i = d.marks.firstIndex(where: { $0.id == morph.found.mark.id }), d.marks[i] == morph.found.mark { d.marks[i] = morphed(morph) }
        if field != nil {   // 쓰는 동안에도 꼬리와 테두리는 보인다. 상자와 글자는 입력 칸이 그 위에 덮어 그린다.
            var w = writing
            // 비치는 상자와 밑칠은 아래 그림이 보여야 해서 늘 여기서 바탕을 그린다.
            let under = w.style == 4 || w.style == 3
            if under { w.bare = true; if w.text.isEmpty { w.text = field!.hint } }
            let shown = under || w.isBox && (w.hasTail || w.rim) && !w.text.isEmpty
            if !shown, w.patch != nil { w.text = ""; d.marks.append(w) }   // 글자는 입력 칸이 보여 주고 바탕만 덮는다.
            if let i = d.marks.firstIndex(where: { $0.id == editing }) { if shown { d.marks[i] = w } else { d.marks.remove(at: i) } } else if shown { d.marks.append(w) }
        }
        editor.renderer.draw(d, in: ctx, at: place ?? held, from: fading)
        if editor.tool != .crop { Renderer.paintOutside(d.marks, of: out, in: ctx) }
        if guides != Snap.Guides() {
            let o = out
            ctx.setStrokeColor(NSColor.systemPink.cgColor); ctx.setLineWidth(1 / k)
            if let x = guides.x { ctx.move(to: CGPoint(x: x, y: o.minY)); ctx.addLine(to: CGPoint(x: x, y: o.maxY)) }
            if let y = guides.y { ctx.move(to: CGPoint(x: o.minX, y: y)); ctx.addLine(to: CGPoint(x: o.maxX, y: y)) }
            ctx.strokePath()
        }
        if field != nil, writing.wrap > 0 {   // 글이 접히는 폭
            let b = writing.textBox.insetBy(dx: -3 / k, dy: -3 / k), c = min(4 / k, b.width / 2, b.height / 2)
            ctx.addPath(CGPath(roundedRect: b, cornerWidth: c, cornerHeight: c, transform: nil))
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor); ctx.setLineWidth(1 / k); ctx.strokePath()
        }
        if let r = readable {
            let r = r.insetBy(dx: -4 / k, dy: -3 / k), c = min(4 / k, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil))
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor); ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1 / k); ctx.drawPath(using: .fillStroke)
        }
        if let hovered, !editor.picked.contains(hovered), hovered != editing, let m = editor.drawing.marks.first(where: { $0.id == hovered }) {
            outline(m, in: ctx, k: k, alpha: 0.5)
        }
        // 여럿을 골랐을 때는 손잡이 없이 테두리만 보인다.
        for m in editor.group.isEmpty ? [] : editor.pickedMarks { outline(m, in: ctx, k: k, alpha: 0.95, apart: true) }
        if let m = editor.selectedMark, editing != m.id {
            outline(m, in: ctx, k: k, alpha: m.isLens ? 0.4 : 1)   // 유리의 모양이 묻히지 않게 옅게 둘러 준다.
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(1.5 / k)
            for (i, h) in grips(m).enumerated() {
                if m.tool == .text, m.isTail(i) {   // 폭과 크기를 바꾸는 흰 손잡이와 헷갈리지 않게 속을 채운다.
                    if !m.hasTail {
                        let b = m.textBox, y = h.y < b.midY ? b.minY - 4 / k : b.maxY + 4 / k
                        ctx.move(to: CGPoint(x: h.x, y: y)); ctx.addLine(to: h); ctx.strokePath()
                    }
                    let dot = CGRect(x: h.x - 5 / k, y: h.y - 5 / k, width: 10 / k, height: 10 / k)
                    ctx.setFillColor(NSColor.controlAccentColor.cgColor); ctx.fillEllipse(in: dot)
                    ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.strokeEllipse(in: dot)
                    continue
                }
                if m.tool == .text, i < 2 {   // 폭을 바꾸는 양옆은 세로로 긴 모양. 작은 글에서는 모서리와 겹치지 않게 짧아진다.
                    let tall = min(16, max(6, (m.textBox.height * k - 1) * 0.5)) / k
                    let bar = CGPath(roundedRect: CGRect(x: h.x - 2.75 / k, y: h.y - tall / 2, width: 5.5 / k, height: tall), cornerWidth: 2.75 / k, cornerHeight: 2.75 / k, transform: nil)
                    ctx.addPath(bar); ctx.drawPath(using: .fillStroke)
                    continue
                }
                let dot = CGRect(x: h.x - 4.5 / k, y: h.y - 4.5 / k, width: 9 / k, height: 9 / k)
                ctx.fillEllipse(in: dot); ctx.strokeEllipse(in: dot)
            }
        }
        ctx.restoreGState()
        if let r = band?.rect.applying(t) {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor); ctx.fill(r)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1); ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        }
        if let s = editor.privacy { drawPrivacy(s, t, in: ctx) }
        frameLast = lean == nil ? nil : frameShown
        if let crop = frameShown { drawCrop(crop.applying(t), whole: editor.paper.applying(t), in: ctx) }
    }
    /// 찾은 곳의 점선 테두리. 가릴 곳은 주황, 뺀 곳은 옅은 회색이다. 확대해도 두께가 같도록 뷰 좌표에서 그린다.
    private func drawPrivacy(_ s: PrivacySearch, _ t: CGAffineTransform, in ctx: CGContext) {
        ctx.saveGState()
        for f in s.items {
            let r = f.rect.applying(t).insetBy(dx: -1.5, dy: -1.5), c = min(4, r.width / 2, r.height / 2), over = spotted == f.id
            let path = CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
            let tint = f.on ? NSColor.systemOrange : NSColor.systemGray
            ctx.addPath(path); ctx.setFillColor(tint.withAlphaComponent((f.on ? 0.28 : 0.06) + (over ? 0.16 : 0)).cgColor); ctx.fillPath()
            // 어떤 바탕에서도 보이게 흰 선 위에 점선을 얹는다.
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.addPath(path); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); ctx.setLineWidth(over ? 3.5 : 3); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.addPath(path); ctx.setStrokeColor(tint.cgColor); ctx.setLineWidth(over ? 2.25 : 1.75); ctx.strokePath()
        }
        ctx.restoreGState()
    }
    private var spotted: UUID?
    /// 작게 보여도 누를 수 있게 둘레에 여유를 준다. 겹치면 가운데가 가까운 쪽이다.
    private func finding(at p: CGPoint) -> UUID? {
        editor.privacy?.items.filter { $0.rect.insetBy(dx: -slack, dy: -slack).contains(p) }
            .min { hypot($0.rect.midX - p.x, $0.rect.midY - p.y) < hypot($1.rect.midX - p.x, $1.rect.midY - p.y) }?.id
    }
    func togglePrivacy() {
        commitText()
        if editor.privacy != nil { editor.stopPrivacy() } else {
            spotted = nil
            editor.findPrivacy()
            zoomToFit()   // 확대한 채로는 화면 밖에서 찾은 곳을 놓치기 쉽다.
        }
        window?.makeFirstResponder(self)
    }
    private func outline(_ m: Mark, in ctx: CGContext, k: CGFloat, alpha: CGFloat, apart: Bool = false) {
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(1.5 / k)
        if m.isLine {
            // 고른 선은 손잡이가 보여 주므로, 올렸을 때만 선을 따라 비춘다.
            guard alpha < 1 else { return }
            ctx.setLineWidth(m.width + 6 / k); ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.3).cgColor)
            ctx.addPath(m.shaft()); ctx.strokePath()
        } else if !m.bands.isEmpty {
            for b in m.bands { ctx.stroke(b) }
        } else {
            // 상자 모양은 테두리가 손잡이를 지나게 한다. 손잡이가 없을 때는 표시의 선에 묻히지 않게 띄운다.
            let r = m.tool == .text ? m.textBox.insetBy(dx: -4 / k, dy: -4 / k) : apart || m.handles.isEmpty || m.tool == .counter ? m.bounds.insetBy(dx: -4 / k, dy: -4 / k) : m.rect, c = min(3 / k, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)); ctx.strokePath()
        }
    }
    /// 화면 선택과 같은 모서리 틀. 확대해도 두께가 같도록 뷰 좌표에서 그린다.
    private func drawCrop(_ r: CGRect, whole: CGRect, in ctx: CGContext) {
        ctx.addRect(whole.insetBy(dx: -1, dy: -1)); ctx.addRect(r)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.55)); ctx.fillPath(using: .evenOdd)
        ctx.setLineWidth(1)
        if cropGrab != nil || editor.leans {   // 끄는 동안 구도를 잡는 삼등분선. 기울일 때는 수평을 견줄 수 있게 촘촘하다.
            let n = editor.leans ? 9 : 3
            for i in 1..<n {
                let x = r.minX + r.width * CGFloat(i) / CGFloat(n), y = r.minY + r.height * CGFloat(i) / CGFloat(n)
                ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY))
                ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y))
            }
            let lines = ctx.path?.copy()
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.25)); ctx.setLineWidth(2); ctx.strokePath()
            if let lines { ctx.addPath(lines) }
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6)); ctx.setLineWidth(1); ctx.strokePath()
        }
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6)); ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5))
        // 확대해서 틀이 화면 밖으로 나가도 잘린 모서리가 엉뚱한 곳에 생기지 않게 그대로 둔다.
        let marks = AreaMarks.corners(r.insetBy(dx: -4, dy: -4), bars: true)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.addPath(marks); ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.45)); ctx.setLineWidth(5); ctx.strokePath()
        ctx.addPath(marks); ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(3); ctx.strokePath()
    }

    // MARK: 마우스

    func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(transform.inverted())
    }
    private func grip(at p: CGPoint) -> Int? {
        guard let m = editor.selectedMark else { return nil }
        let reach = 9 / transform.a
        // 작은 글도 안쪽을 잡으면 옮겨지게 한다.
        if m.tool == .text, m.textBox.insetBy(dx: 2 / transform.a, dy: 2 / transform.a).contains(p) { return nil }
        if m.tool == .counter, !m.hasTail, hypot(p.x - m.start.x, p.y - m.start.y) < m.counterRadius { return nil }
        func far(_ q: CGPoint) -> CGFloat { hypot(q.x - p.x, q.y - p.y) }
        guard let near = grips(m).enumerated().min(by: { far($0.element) < far($1.element) }), far(near.element) < reach else { return nil }
        return near.offset
    }
    // MARK: 여러 표시

    /// 빈 곳을 끌어 그리는 고르기 상자. base는 ⇧를 누르고 시작했을 때 이미 고른 것.
    private var band: (from: CGPoint, rect: CGRect, base: Set<UUID>)?
    /// 함께 옮기는 표시들의 처음 자리.
    private var hauled: [Mark] = []
    /// 끌지 않고 놓으면 이 표시 하나만 고른다.
    private var alone: UUID?

    /// 선택 도구로 눌렀을 때 여러 표시를 다루는 경우면 true.
    private func beginGroup(at p: CGPoint, _ event: NSEvent) -> Bool {
        guard editor.tool == .select, grip(at: p) == nil else { return false }
        let shift = event.modifierFlags.contains(.shift)
        // 이미 고른 것 위라면 겹친 다른 표시보다 먼저다.
        guard let m = (shift ? nil : editor.pickedMarks.last { $0.hit(p, slack: slack, inside: false) }) ?? target(at: p) else {
            band = (p, CGRect(origin: p, size: .zero), shift ? editor.picked : [])
            if !shift { editor.selected = nil }
            return true
        }
        if shift {
            editor.togglePick(m.id)
            guard editor.picked.contains(m.id) else { return true }
        } else {
            guard editor.group.contains(m.id) else { return false }
            alone = m.id
        }
        hauled = editor.pickedMarks
        cloning = event.modifierFlags.contains(.option)
        NSCursor.closedHand.set()
        return true
    }
    private func dragGroup(to p: CGPoint, snaps: Bool) {
        guard let from = lastPoint else { return }
        if let b = band {
            let r = CGRect(x: min(from.x, p.x), y: min(from.y, p.y), width: abs(p.x - from.x), height: abs(p.y - from.y))
            band = (from, r, b.base)
            editor.pick(b.base.union(editor.inside(r)))
            return
        }
        if !started {   // 실제로 끌기 시작할 때 한 번만
            alone = nil; started = true
            editor.checkpoint()
            if hauled.contains(where: { $0.tool == .image }) { holdImage() }
            if cloning {
                cloning = false
                hauled = editor.copies(of: hauled)
                editor.drawing.marks += hauled
                editor.pick(Set(hauled.map(\.id)))
            }
        }
        let ids = Set(hauled.map(\.id))
        var d = CGPoint(x: p.x - from.x, y: p.y - from.y)
        if snaps, let first = hauled.first {
            let box = hauled.dropFirst().reduce(first.snapRect) { $0.union($1.snapRect) }
            // 이미지를 함께 옮기면 종이의 끝도 바뀌므로 나머지 표시와 원래 이미지에만 맞춘다.
            let images = hauled.contains { $0.tool == .image }
            let base = images ? editor.renderer.baseRect(editor.drawing) : editor.renderer.contentRect(editor.drawing)
            let s = Snap(to: [base] + editor.drawing.marks.filter { !ids.contains($0.id) }.map(\.snapRect), reach: 6 / transform.a).move(box.offsetBy(dx: d.x, dy: d.y))
            d.x += s.dx; d.y += s.dy
            guides = s.guides
        }
        d = editor.limited(d, moving: hauled)
        let now = Dictionary(uniqueKeysWithValues: hauled.map { m in var m = m; m.offset(d.x, d.y); return (m.id, m) })
        var all = editor.drawing.marks
        for i in all.indices { if let m = now[all[i].id] { all[i] = m } }
        editor.drawing.marks = all
        editor.quiet = true
    }
    private var started = false
    private func endGroup() {
        if let id = alone { editor.selected = id }
        if started { editor.dropCheckpointIfUnchanged() }
        band = nil; hauled = []; alone = nil; started = false; cloning = false
    }
    override func selectAll(_ sender: Any?) {
        commitText()
        editor.pickAll()
        needsDisplay = true
    }

    /// 손잡이가 보이는 자리. 글은 글자를 가리지 않게 테두리 위에 놓는다.
    private func grips(_ m: Mark) -> [CGPoint] {
        // 꼬리를 꺼내는 손잡이는 고른 테두리의 모서리에 놓는다.
        if m.tool == .counter, !m.hasTail { let o = 4 / transform.a; return m.handles.map { CGPoint(x: $0.x + o, y: $0.y - o) } }
        guard m.tool == .text else { return m.handles }
        let b = m.textBox, o = 4 / transform.a
        return m.handles.enumerated().map { i, p in
            guard m.isTail(i) else { return CGPoint(x: p.x + (p.x > b.midX ? o : -o), y: p.y + (abs(p.y - b.midY) < 0.01 ? 0 : p.y > b.midY ? o : -o)) }
            if m.hasTail { return p }
            // 아래 가운데에서 조금 떨어뜨린다. 아래 막대에 가리는 자리면 위쪽에 둔다.
            let gap = 18 / transform.a
            return CGPoint(x: p.x, y: (b.minY - gap) * transform.a + transform.ty < 76 ? b.maxY + gap : b.minY - gap)
        }
    }
    /// 지금 도구로 잡을 수 있는 표시. 텍스트 도구는 글만 잡아서 다른 표시 위에도 새로 쓸 수 있다.
    private func target(at p: CGPoint) -> Mark? {
        switch editor.tool {
        case .select: editor.drawing.top(at: p, slack: slack)
        case .text: editor.drawing.marks.last { $0.tool == .text && $0.hit(p) }
        case .counter: editor.drawing.marks.last { $0.tool == .counter && $0.hit(p, slack: slack) }
        case .crop, .image: nil
        default: editor.drawing.mark(at: p, slack: slack)
        }
    }
    /// 작게 보일 때도 화면에서 5포인트쯤은 빗나가도 잡힌다.
    var slack: CGFloat { max(6, 5 / transform.a) }
    /// 그리는 도구인지. 클릭하면 표시를 고르고, 끌면 고른 표시를 옮기거나 새로 그린다.
    private var draws: Bool { ![.select, .text, .crop, .image].contains(editor.tool) }
    /// 그리는 도구로 여기서 끌면 고른 표시가 옮겨지는지.
    private func holds(_ p: CGPoint) -> Bool {
        if let m = editor.selectedMark, m.tool != .image, m.hit(p, slack: slack, inside: false) { return true }
        return editor.tool == .counter && target(at: p) != nil
    }
    private func cropHandle(at p: CGPoint) -> AreaMath.Handle? {
        guard let r = editor.cropDraft else { return nil }
        let h = AreaMath.handle(at: p, of: r, reach: 10 / transform.a)
        // 아직 자르지 않았으면 안쪽을 끌어 새 틀을 그린다.
        return h == .move && r == editor.paper ? nil : h
    }

    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func cursorUpdate(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) { pointed = nil; if hovered != nil { hovered = nil; needsDisplay = true }; if readable != nil { readable = nil; needsDisplay = true }; NSCursor.arrow.set() }
    override func flagsChanged(with event: NSEvent) { if let pointed, editor.tool == .text { lookForText(at: pointed, event.modifierFlags) }; super.flagsChanged(with: event) }
    /// 누르면 고쳐질 글이 있으면 비춘다. ⌥를 누르면 그 위에 새 글을 쓰므로 비추지 않는다.
    private func lookForText(at spot: CGPoint, _ flags: NSEvent.ModifierFlags) {
        let p = convert(spot, from: nil).applying(transform.inverted())
        let free = editor.tool == .text && !spaceHeld && editor.privacy == nil && !flags.contains(.option) && field?.string.isEmpty ?? true
        let text = free && grip(at: p) == nil && target(at: p) == nil ? editor.phrase(at: p)?.rect : nil
        if text != readable { readable = text; needsDisplay = true }
    }
    private func placeHint() {
        guard let readable else { editHint.hide(); return }
        editHint.show(over: readable.applying(transform).insetBy(dx: -4, dy: -3), in: bounds)
    }
    private func hover(_ event: NSEvent) {
        // 위에 뜬 막대에 올렸으면 캔버스가 아니다.
        let top = window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
        let mine = top === self
        let p = point(event)
        if editor.privacy != nil {
            let now = mine ? finding(at: p) : nil
            if now != spotted || hovered != nil { spotted = now; hovered = nil; needsDisplay = true }
            if mine { cursor(at: p).set() } else if top == nil || top?.isDescendant(of: self) == false { NSCursor.arrow.set() }
            return
        }
        let now = mine ? target(at: p)?.id : nil
        if now != hovered { hovered = now; needsDisplay = true }
        pointed = mine ? event.locationInWindow : nil
        if mine { lookForText(at: event.locationInWindow, event.modifierFlags) } else if readable != nil { readable = nil; needsDisplay = true }
        if mine { cursor(at: p).set() } else if top == nil || top?.isDescendant(of: self) == false { NSCursor.arrow.set() }
    }
    func cursor(at p: CGPoint) -> NSCursor {
        if spaceHeld { return panFrom == nil ? .openHand : .closedHand }
        if editor.privacy != nil { return finding(at: p) == nil ? .arrow : .pointingHand }
        switch editor.tool {
        case .select, .text, _ where draws && (grip(at: p) != nil || holds(p)):
            if let i = grip(at: p), let m = editor.selectedMark {
                if m.isLine || m.isTail(i) { return .crosshair }
                if m.tool == .pointer { return AreaMath.Handle(x: m.hot.x < 0.5 ? 1 : -1, y: m.hot.y < 0.5 ? 1 : -1).cursor }
                if m.tool == .text, i < 2 { return .resizeLeftRight }
                return [AreaMath.Handle(x: -1, y: -1), .init(x: 1, y: -1), .init(x: 1, y: 1), .init(x: -1, y: 1)][m.tool == .text ? i - 2 : i].cursor
            }
            return draws || hovered != nil ? .openHand : editor.tool == .text ? .iBeam : .arrow
        case .highlight where editor.style == 2 && editor.textLines?.line(at: p) != nil: return .iBeam
        case .crop: return cropHandle(at: p)?.cursor ?? .crosshair
        default: return .crosshair
        }
    }

    override func mouseDown(with event: NSEvent) {
        // 번호와 글은 누르기만 해도 생긴다. 팝업을 닫으려던 클릭으로는 만들지 않고, 쓰던 글도 마치지 않는다.
        if [.counter, .text].contains(editor.tool), editor.privacy == nil, !spaceHeld, editor.popup.wasClosed(by: event) {
            let p = point(event)
            if grip(at: p) == nil, target(at: p) == nil { _ = editor.popup.close(); lastPoint = nil; return }
        }
        sharpening?.cancel(); editor.quiet = false; editor.renderer.live = false
        held = editor.drawing.stage.balance && editor.tool != .crop ? editor.renderer.layout(visibleDrawing) : nil
        window?.makeFirstResponder(self)
        if spaceHeld { panFrom = convert(event.locationInWindow, from: nil); NSCursor.closedHand.set(); return }
        if editor.privacy != nil {   // 고르는 동안에는 찾은 곳만 넣고 뺀다. 실수로 다른 표시를 옮기지 않는다.
            lastPoint = nil; moving = nil; grabbed = nil
            if let id = finding(at: point(event)) { editor.togglePrivacy(id) }
            needsDisplay = true
            return
        }
        if event.clickCount > 1, field?.fresh == true { return }   // 더블클릭해도 첫 클릭으로 연 글이 닫히지 않게 한다.
        awaited = nil; textFrom = nil
        let wrote = field.map { !$0.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || writing.patch != nil } ?? false
        commitText(select: editor.tool == .text)
        let p = point(event)
        lastPoint = p
        pulled = false
        grabbed = nil; moving = nil; sizing = nil; pinned = nil
        pause?.work.cancel(); pause = nil; neat = nil
        endGroup()
        if beginGroup(at: p, event) { needsDisplay = true; return }
        switch editor.tool {
        case .text where grip(at: p) == nil && target(at: p) == nil:
            // 쓰던 글이 있으면 바깥 클릭은 마치기만 한다. 새 글은 그다음 클릭부터.
            if wrote { break }
            editor.selected = nil
            // 이미지 속 글을 누르면 그 글을 고친다. ⌥를 누르면 그 위에 새 글을 쓴다.
            let over = event.modifierFlags.contains(.option)
            if !over, rewrite(at: p) { field?.fresh = true; break }
            beginText(at: p)
            textFrom = p
            if !over, editor.textLines == nil { awaited = p; field?.hold() }   // 아직 찾는 중이면 안내 글이 번쩍이지 않게 한다.
        case .select, .text, _ where draws && (grip(at: p) != nil || holds(p)):
            grabbed = grip(at: p)
            if let i = grabbed, let m = editor.selectedMark {
                editor.checkpoint()
                if m.tool == .image { holdImage() }
                if m.isTail(i) {
                    pulling = grips(m)[i]
                    if event.clickCount == 2, m.hasTail { update(m.id) { $0.tail = .zero }; grabbed = nil; needsDisplay = true }   // 더블클릭하면 다시 반듯하게
                    return
                }
                if m.tool == .text {
                    if i < 2, event.clickCount == 2 { update(m.id) { $0.wrap = 0 }; needsDisplay = true }   // 더블클릭하면 글에 맞는 폭으로
                    sizing = editor.selectedMark
                    return
                }
                if m.tool == .pointer {
                    if event.clickCount == 2 { update(m.id) { $0.resizePointer(1) }; needsDisplay = true }   // 더블클릭하면 찍을 때의 크기로
                    return
                }
                if i == 2 && m.isLine { return }
                let fixed = m.anchor(for: i), moving = m.handles[i]
                // 항상 end가 움직이는 쪽이 되게 한다. 화살표는 방향이 뒤집히지 않도록 그대로 둔다.
                if !m.isLine { update(m.id) { $0.start = fixed; $0.end = moving } }
                return
            }
            // 그리는 도구에서는 이미 고른 것을 옮긴다. 겹친 다른 표시로 바뀌지 않는다.
            if !draws || !(editor.selectedMark?.hit(p, slack: slack, inside: false) ?? false) { editor.selected = target(at: p)?.id }
            if event.clickCount == 2, let m = editor.selectedMark, m.tool == .text { beginText(at: m.start, editing: m); return }
            moving = editor.selectedMark
            if moving?.tool == .image { holdImage() }
            cloning = event.modifierFlags.contains(.option) && moving?.erased == false
            pinned = moving.flatMap { !cloning && $0.hasTail && $0.body.insetBy(dx: -2, dy: -2).contains(p) ? $0.tip : nil }
            editor.checkpoint()
            if moving != nil { NSCursor.closedHand.set() }
        case .crop:
            guard let r = editor.cropDraft else { return }
            let h = cropHandle(at: p)
            if event.clickCount == 2, h == .move { editor.settleCrop(); return }
            cropGrab = (h, r, p)
            if h == .move { NSCursor.closedHand.set() }
        case .counter:
            editor.selected = nil
            editor.checkpoint()
            let m = editor.newMark(p)
            editor.drawing.marks.append(m)
            editor.chosenNumber = nil
            // 놓은 채로 끌면 자리를 다듬는다.
            editor.selected = m.id
            moving = m
        default:
            // 고른 표시의 색과 굵기가 아니라 이 도구의 모양으로 그린다.
            editor.selected = nil
            draft = editor.newMark(p)
            inked = event.timestamp
        }
        needsDisplay = true
    }

    /// 놓은 뒤 화면이 다 맞춰지고 멈추면 원본으로 또렷하게 다시 그린다. 움직이는 도중에 하면 끊겨 보인다.
    private var sharpening: DispatchWorkItem?
    private func sharpen() {
        sharpening?.cancel()
        guard editor.renderer.live else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isMoving { self.sharpen(); return }
            self.editor.renderer.live = false
            self.prepareScreen()
            self.needsDisplay = true
        }
        sharpening = w
        Moment.after(0.12, w)
    }
    private func holdImage() {
        heldCamera = shown ?? goal
        editor.renderer.warm(editor.drawing)
        editor.renderer.live = true
    }
    private func update(_ id: UUID?, _ change: (inout Mark) -> Void) {
        if let i = editor.drawing.marks.firstIndex(where: { $0.id == id }) { change(&editor.drawing.marks[i]) }
    }
    /// Shift: 선은 45도 단위, 상자는 정사각형.
    private func constrain(_ p: CGPoint, from s: CGPoint, line: Bool) -> CGPoint {
        if line {
            let len = hypot(p.x - s.x, p.y - s.y), a = (atan2(p.y - s.y, p.x - s.x) / (.pi / 4)).rounded() * .pi / 4
            return CGPoint(x: s.x + cos(a) * len, y: s.y + sin(a) * len)
        }
        let side = max(abs(p.x - s.x), abs(p.y - s.y))
        return CGPoint(x: s.x + (p.x < s.x ? -side : side), y: s.y + (p.y < s.y ? -side : side))
    }

    private func snap(without id: UUID?) -> Snap {
        // 이미지는 이미지끼리 맞춘다. 종이의 끝은 지금 옮기는 이미지에 따라 바뀌므로 쓰지 않는다.
        if let id, editor.drawing.marks.contains(where: { $0.id == id && $0.tool == .image }) {
            return Snap(to: [editor.renderer.baseRect(editor.drawing)] + editor.drawing.marks.filter { $0.id != id && $0.tool == .image }.map(\.rect), reach: 6 / transform.a)
        }
        let base = editor.tool == .crop ? editor.paper : editor.renderer.contentRect(editor.drawing)
        let others = editor.tool == .crop ? [] : editor.drawing.marks.filter { $0.id != id }.map(\.snapRect) + editor.drawing.marks.compactMap { $0.patch?.rect }   // 원래 자리에 다시 맞추기 쉽게 한다.
        return Snap(to: [base] + others, reach: 6 / transform.a)
    }

    override func mouseDragged(with event: NSEvent) {
        if let from = panFrom {
            let v = convert(event.locationInWindow, from: nil)
            pan(v.x - from.x, v.y - from.y)
            panFrom = v
            return
        }
        var p = point(event)
        guides = Snap.Guides()
        // ⌘를 누르고 있으면 붙지 않는다.
        let snaps = !event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        if !pulled, arranging || cropGrab != nil, let from = lastPoint {
            guard hypot(p.x - from.x, p.y - from.y) * transform.a > 3 else { return }
            pulled = true
        }
        if let from = textFrom { stretchText(from, to: p); return }
        if band != nil || !hauled.isEmpty { dragGroup(to: p, snaps: snaps); needsDisplay = true; return }
        if let g = cropGrab {
            dragCrop(g, to: p, square: shift, snaps: snaps)
        } else if arranging, let i = grabbed, let m = editor.selectedMark {
            if m.tool == .text, let old = sizing, let from = lastPoint {
                let grip = old.handles[i], q = CGPoint(x: grip.x + p.x - from.x, y: grip.y + p.y - from.y)
                if i < 2 { update(m.id) { $0 = old.wrapped(to: q.x, left: i == 1) } } else {
                    // 대각선 방향으로 끈 만큼만 본다. 크기는 1pt씩 바뀐다.
                    let a = old.handles[2 + i % 4], v = CGPoint(x: grip.x - a.x, y: grip.y - a.y)
                    let k = ((q.x - a.x) * v.x + (q.y - a.y) * v.y) / max(1, v.x * v.x + v.y * v.y)
                    let pt = (old.fontSize / editor.scale * k).rounded(), limits = Editor.textLimits
                    let size = min(CGFloat(limits.upperBound), max(CGFloat(limits.lowerBound), pt)) * editor.scale
                    update(m.id) { $0 = old.resized(fontSize: size, corner: i) }
                    editor.syncStyle()
                }
                needsDisplay = true
                return
            }
            if m.isTail(i) {   // 손잡이를 잡은 자리만큼 어긋난 채로 따라가서 처음에 튀지 않는다.
                guard let from = lastPoint else { return }
                let q = CGPoint(x: pulling.x + p.x - from.x, y: pulling.y + p.y - from.y)
                update(m.id) { $0.point(to: shift ? constrain(q, from: CGPoint(x: m.body.midX, y: m.body.midY), line: true) : q) }
                needsDisplay = true
                return
            }
            if m.tool == .pointer {   // 짚는 곳은 그대로 두고 커진다.
                let g = m.pointerGrip, v = CGPoint(x: g.x - m.spot.x, y: g.y - m.spot.y), k = ((p.x - m.spot.x) * v.x + (p.y - m.spot.y) * v.y) / max(1, v.x * v.x + v.y * v.y)
                update(m.id) { $0.resizePointer(m.pointerSize * k) }
                needsDisplay = true
                return
            }
            if m.isLine, i == 2 {   // 곡선의 가운데. 거의 곧으면 곧게 붙는다.
                update(m.id) { $0.bendTo(p); if snaps, abs($0.bend.y) < 0.025 { $0.bend = CGPoint(x: 0, y: 0.0001) } }
                needsDisplay = true
                return
            }
            let fixed = m.isLine ? m.anchor(for: i) : m.start
            if m.tool == .image {   // 이미지는 비율을 지킨다.
                if snaps { (p, guides) = snap(without: m.id).point(p) }
                let k = m.pixels.width / m.pixels.height, limit = max(editor.paper.width, editor.paper.height) * 2
                let w = min(limit, max(24 / transform.a, abs(p.x - fixed.x), abs(p.y - fixed.y) * k)).rounded(), h = max(1, (w / k).rounded())
                update(m.id) { $0.end = CGPoint(x: fixed.x + (p.x < fixed.x ? -w : w), y: fixed.y + (p.y < fixed.y ? -h : h)) }
                needsDisplay = true
                return
            }
            if shift { p = constrain(p, from: fixed, line: m.isLine) } else if snaps { (p, guides) = snap(without: m.id).point(p) }
            update(m.id) { if m.isLine, i == 0 { $0.start = p } else { $0.end = p } }
        } else if arranging, let from = lastPoint, var m = moving {
            if cloning {
                cloning = false
                m = m.copy()
                if m.tool == .counter { m.number = editor.nextNumber }
                editor.drawing.marks.append(m)
                editor.selected = m.id
                moving = m
            }
            m.offset(p.x - from.x, p.y - from.y)
            if snaps, m.tool != .pointer {   // 포인터는 짚을 곳에 정확히 놓는다.
                let s = snap(without: m.id).move(m.snapRect)
                m.offset(s.dx, s.dy)
                guides = s.guides
            }
            if m.tool == .image {
                let b = editor.reach(for: m), r = m.rect
                m.offset(min(max(r.minX, b.minX), b.maxX - r.width).rounded() - r.minX, min(max(r.minY, b.minY), b.maxY - r.height).rounded() - r.minY)
            }
            if let pinned { m.tail = CGPoint(x: pinned.x - m.start.x, y: pinned.y - m.start.y) }
            update(m.id) { $0 = m }
            editor.quiet = true
        } else if let d = draft {
            hovered = nil
            if neat != nil { stretch(to: p, square: shift, snaps: snaps); needsDisplay = true; return }
            if d.tool == .highlight, d.style == 2, snaps, let bands = editor.textLines?.select(from: d.start, to: p) {
                draft?.points = bands.flatMap { [$0.origin, CGPoint(x: $0.maxX, y: $0.maxY)] }
            } else if d.isStroke {
                if let q = d.points.last, hypot(p.x - q.x, p.y - q.y) >= 2 {
                    draft?.points.append(p)
                    if let w = d.weights.last {
                        let dt = event.timestamp > inked ? event.timestamp - inked : Moment.frame
                        draft?.weights.append(Nib.next(w, speed: hypot(p.x - q.x, p.y - q.y) * transform.a / dt, pressure: event.subtype == .tabletPoint ? CGFloat(event.pressure) : nil, after: dt))
                        inked = event.timestamp
                    }
                }
                waitForRest(p)
            } else {
                draft?.points = []
                if shift { p = constrain(p, from: d.start, line: d.isLine) } else if snaps { (p, guides) = snap(without: nil).point(p) }
            }
            draft?.end = p
        }
        needsDisplay = true
    }
    // MARK: 멈추면 반듯하게

    /// 손을 떼지 않고 이만큼 머물면 알아본다.
    static let restTime = 0.5
    /// 손떨림보다 크게 움직이면 처음부터 다시 잰다.
    private func waitForRest(_ p: CGPoint) {
        if let r = pause, hypot(p.x - r.at.x, p.y - r.at.y) * transform.a < 3 { return }
        pause?.work.cancel()
        let w = DispatchWorkItem { [weak self] in self?.straighten(p) }
        pause = (p, w)
        Moment.after(Self.restTime, w)
    }
    private func straighten(_ p: CGPoint) {
        guard let d = draft, neat == nil, var found = Neat.find(d, unit: 1 / transform.a) else { return }
        // 이어서 끌면 손에 가까운 모서리가 따라온다.
        if found.mark.tool == .rect || found.mark.tool == .ellipse {
            let r = found.mark.rect, right = p.x > r.midX, up = p.y > r.midY
            found.mark.start = CGPoint(x: right ? r.minX : r.maxX, y: up ? r.minY : r.maxY)
            found.mark.end = CGPoint(x: right ? r.maxX : r.minX, y: up ? r.maxY : r.minY)
        }
        neat = (found, d, p, false)
        draft = found.mark
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if !Motion.still, window?.isVisible == true {   // 보이지 않는 창은 움직이지 않는다.
            morph = (d, found, 0)
            morphing = Frames(self) { [weak self] step in
                guard let self, self.morph != nil else { return }
                self.morph!.time += min(0.05, step.long)
                if self.morph!.time >= 0.2 { self.endMorph() }
                self.needsDisplay = true
            }
        }
        needsDisplay = true
    }
    private func endMorph() { morph = nil; morphing?.invalidate(); morphing = nil }
    private func morphed(_ m: (drawn: Mark, found: Neat, time: Double)) -> Mark {
        let u = 1 - CGFloat(min(1, m.time / 0.2)), t = 1 - u * u * u
        var out = m.drawn
        out.points = zip(out.points, m.found.places).map { Neat.mix($0, $1, t) }
        out.weights = out.weights.map { $0 + (1 - $0) * t }
        return out
    }
    /// 반듯해진 뒤 손을 떼지 않고 끌면 크기와 방향을 맞춘다.
    private func stretch(to p: CGPoint, square: Bool, snaps: Bool) {
        guard let n = neat else { return }
        guard n.moved || hypot(p.x - n.from.x, p.y - n.from.y) * transform.a > 4 else { return }
        let base = n.found.mark
        // 닫힌 마커 자국은 점으로 된 선이라 늘리지 않는다.
        guard !base.isStroke || base.points.count == 3 else { return }
        neat!.moved = true; endMorph()
        var m = base, end = CGPoint(x: base.end.x + p.x - n.from.x, y: base.end.y + p.y - n.from.y)
        if square { end = constrain(end, from: base.start, line: base.isLine || base.isStroke) } else if snaps { (end, guides) = snap(without: nil).point(end) }
        m.end = end
        if m.isStroke { m.points = [m.start, Neat.mix(m.start, end, 0.5), end] }
        draft = m
    }

    private func dragCrop(_ g: (handle: AreaMath.Handle?, rect: CGRect, from: CGPoint), to raw: CGPoint, square: Bool, snaps: Bool) {
        let full = editor.paper, ratio = square ? 1 : editor.cropRatio
        if g.handle == .move {
            var r = AreaMath.move(g.rect, by: CGPoint(x: raw.x - g.from.x, y: raw.y - g.from.y), in: full)
            if snaps {
                let s = snap(without: nil).move(r)
                r = AreaMath.move(r, by: CGPoint(x: s.dx, y: s.dy), in: full)
                guides = s.guides
            }
            editor.cropDraft = r
            return
        }
        var p = raw
        if snaps, ratio == nil { (p, guides) = snap(without: nil).point(p) }
        if let h = g.handle {
            // 한 방향만 바뀌는 변에서는 다른 방향의 안내선을 보이지 않는다.
            if h.x == 0 { guides.x = nil }
            if h.y == 0 { guides.y = nil }
            let r = AreaMath.resize(g.rect, h, to: p, ratio: ratio, in: full)
            if r.width >= 8, r.height >= 8 { editor.cropDraft = r }
        } else {
            let a = CGPoint(x: min(max(g.from.x, full.minX), full.maxX), y: min(max(g.from.y, full.minY), full.maxY))
            let r = AreaMath.rect(from: a, to: p, ratio: ratio, in: full)
            if r.width >= 8, r.height >= 8 { editor.cropDraft = r }
        }
    }

    override func mouseUp(with event: NSEvent) {
        // 끄는 동안 바뀐 자리를 먼저 받아들여, 놓을 때 배경이 튀지 않고 이어서 움직이게 한다.
        if editor.quiet { sync(animated: true) }
        // 빈 둘레를 재서 자리를 정하는 배경은 정확히 다시 재야 한다.
        if editor.drawing.stage.balance { editor.renderer.live = false } else { sharpen() }
        editor.quiet = false
        defer {
            if held != nil || heldCamera != nil { held = nil; heldCamera = nil; editor.refindText(); sync(animated: true) }
        }
        guides = Snap.Guides()
        needsDisplay = true
        defer { hover(event) }
        if panFrom != nil { panFrom = nil; return }
        cropGrab = nil
        if band != nil || !hauled.isEmpty { endGroup(); lastPoint = nil; return }
        if arranging, moving != nil || grabbed != nil || lastPoint != nil {
            // 끝을 덮을 만큼 가까이 놓았으면 꼬리를 없앤다. 놓기 전에는 다시 멀어지면 이어진다.
            if pinned != nil, let m = editor.selectedMark, !m.hasTail { update(m.id) { $0.tail = .zero } }
            editor.dropCheckpointIfUnchanged()
            grabbed = nil; moving = nil; sizing = nil; cloning = false; pinned = nil
        }
        lastPoint = nil
        pause?.work.cancel(); pause = nil
        guard var m = draft else { return }
        draft = nil
        if let n = neat {   // 실행 취소하면 먼저 그은 그대로로, 한 번 더 하면 긋기 전으로 돌아간다.
            neat = nil
            editor.checkpoint(); editor.drawing.marks.append(n.drawn)
            editor.checkpoint(); editor.drawing.marks[editor.drawing.marks.count - 1] = m
            return
        }
        if let first = m.bands.first {   // 글자 줄은 칠한 자리 전체를 테두리로 삼는다.
            let all = m.bands.reduce(first) { $0.union($1) }
            m.start = all.origin
            m.end = CGPoint(x: all.maxX, y: all.maxY)
        } else if m.tool == .highlight, m.style == 2 { m.style = 0 }
        // 끌지 않고 눌렀다 뗐으면 그 자리의 표시를 고른다. 손떨림은 끈 것으로 치지 않는다.
        guard m.isStroke ? m.points.count > 2 : hypot(m.end.x - m.start.x, m.end.y - m.start.y) > max(4, 3 / transform.a) else {
            editor.selected = target(at: m.start)?.id
            return
        }
        editor.checkpoint()
        editor.drawing.marks.append(m)
        // 바로 다듬을 수 있게 골라 둔다. 이어서 긋는 펜은 방해되지 않게 그대로 둔다.
        if !m.isStroke { editor.selected = m.id }
    }

    // MARK: 자판

    /// 창이 처음 그려질 때 뷰가 다시 붙으면서 입력 대상이 풀린다. 열자마자 단축키가 되도록 다시 잡는다.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window, w.firstResponder === w else { return }
            w.makeFirstResponder(self)
        }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, editor.popup.close() { return }
        let code = event.keyCode, flags = event.modifierFlags
        let plain = flags.intersection([.command, .control, .option]).isEmpty
        if let s = editor.privacy, [53, 36, 76, 51, 117].contains(code) {
            if code == 53 { editor.stopPrivacy() } else if code == 36 || code == 76, !event.isARepeat { if s.items.isEmpty, !s.looking { editor.stopPrivacy() } else if s.picked > 0 { editor.hidePrivacy() } }
            return
        }
        switch code {
        case 46 where plain && flags.contains(.shift): togglePrivacy()
        case 49:
            if !spaceHeld { spaceHeld = true; NSCursor.openHand.set() }
        case 51, 117: editor.deleteSelected()
        case 53:   // 자르기 → 선택 해제 → 배경 패널 → 선택 도구 순서로 한 단계씩 물러난다.
            if editor.tool == .crop { editor.cancelCrop() } else if editor.showsPanel, editor.picked.isEmpty { editor.closePanel() } else if !editor.picked.isEmpty { editor.selected = nil } else { editor.tool = .select }
        case 36, 76:
            if !event.isARepeat, let m = editor.selectedMark, m.tool == .text { beginText(at: m.start, editing: m) } else { editor.settleCrop() }
        case 33 where plain && editor.styledTool == .pixelate: editor.strength = max(0, editor.strength - 0.125)
        case 30 where plain && editor.styledTool == .pixelate: editor.strength = min(1, editor.strength + 0.125)
        case 33 where plain && editor.styledTool == .spotlight: if editor.style == Lens.style { editor.setPower(editor.power - 0.5) }
        case 30 where plain && editor.styledTool == .spotlight: if editor.style == Lens.style { editor.setPower(editor.power + 0.5) }
        case 33 where plain && editor.styledTool == .text: editor.stepTextSize(false)
        case 30 where plain && editor.styledTool == .text: editor.stepTextSize(true)
        case 33 where plain: editor.thickness = max(2, editor.thickness.rounded() - 1)
        case 30 where plain: editor.thickness = min(12, editor.thickness.rounded() + 1)
        case 11 where plain: editor.toggleBackdrop()
        case 14 where plain: editor.toggleTone()
        case 42 where plain: if !editor.drawing.tone.plain, !editor.comparing { editor.comparing = true }
        case 123...126:
            let n: CGFloat = (flags.contains(.shift) ? 10 : 1) * editor.scale
            let dx = code == 123 ? -n : code == 124 ? n : 0, dy = code == 125 ? -n : code == 126 ? n : 0
            if let r = editor.cropDraft { editor.cropDraft = AreaMath.move(r, by: CGPoint(x: dx, y: dy), in: editor.paper) } else { editor.changeSelected { $0.offset(dx, dy) } }
        default:
            guard plain, let tool = Tool.allCases.first(where: { $0.key.code == code }) else { super.keyDown(with: event); return }
            pick(tool)
        }
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { spaceHeld = false; NSCursor.arrow.set() } else if event.keyCode == 42 { editor.comparing = false } else { super.keyUp(with: event) } }
    func pick(_ tool: Tool) {
        if tool == .image { chooseImages(); return }
        commitText()
        editor.stopPrivacy()
        editor.selected = nil
        editor.tool = tool
        window?.makeFirstResponder(self)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if field == nil, orderKey(event) { return true }
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]) == .command else { return super.performKeyEquivalent(with: event) }
        switch event.keyCode {
        case 24, 69: zoomStep(1)
        case 27, 78: zoomStep(-1)
        case 29, 82: zoomToFit()
        case 18, 83: zoom(to: 100)
        case 1 where event.modifierFlags.contains(.shift): saveProject()
        case 15 where field == nil: editor.turn(.right)
        case 37 where field == nil: editor.turn(.left)
        case 9 where field == nil && paste(asImage: event.modifierFlags.contains(.shift)): break
        case 2 where field == nil && !editor.picked.isEmpty: editor.duplicateSelected()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // MARK: 텍스트 입력

    /// 글을 놓고 떼기 전에 끌면 그 폭 안에서 글이 접힌다.
    private func stretchText(_ from: CGPoint, to p: CGPoint) {
        guard field?.string.isEmpty == true, editing == nil, textWrap > 0 || abs(p.x - from.x) * transform.a > 8 else { return }
        awaited = nil
        textOrigin.x = min(from.x, p.x); textWrap = 0
        let m = writing
        textWrap = max(m.fontSize * 1.5, abs(p.x - from.x) - m.boxPad * 2); textOrigin.x += m.boxPad
        placeField(); needsDisplay = true
    }
    /// 입력하는 동안의 표시. 색이나 모양을 바꾸면 바로 따라간다.
    private var writing: Mark {
        var m = editing.flatMap { id in editor.drawing.marks.first { $0.id == id } } ?? editor.newMark(textOrigin)
        m.tool = .text
        m.text = field?.string ?? m.text
        if editing == nil { m.wrap = textWrap }
        return m
    }
    /// 이미 있는 텍스트를 주면 그 글을 고친다.
    /// 여기 있는 이미지 속 글을 그 자리에서 고친다. 가리킨 낱말이 골라진 채로 열린다.
    @discardableResult private func rewrite(at p: CGPoint) -> Bool {
        guard let found = editor.phrase(at: p) else { return false }
        guard let m = editor.rewritten(found) else { return false }
        commitText()
        editor.checkpoint()
        editor.drawing.marks.append(m)
        editor.selected = m.id
        seed = m; readable = nil
        beginText(at: m.start, editing: m)
        field?.setSelectedRange(found.range)
        return true
    }
    private func beginText(at p: CGPoint, editing m: Mark? = nil) {
        textOrigin = p; textWrap = 0
        editing = m?.id
        readable = nil
        needsDisplay = true
        let f = TextEntry(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        f.setUp()
        f.string = m?.text ?? ""
        if m?.patch != nil { f.hint = L("비우면 지워집니다") }
        f.delegate = self
        addSubview(f)
        field = f
        styleField()
        window?.makeFirstResponder(f)
        if m != nil { f.selectAll(nil) }
    }
    private func styleField() { placeField() }
    /// 글자가 그림에 들어갈 자리와 같은 곳, 같은 크기로 보이게 한다.
    private func placeField() {
        guard let f = field else { return }
        var m = writing
        if m.patch == nil { f.hint = m.style == 5 ? L("cmd+C처럼 쓰면 자판으로") : L("텍스트  ⇧↩ 줄바꿈") }
        // 자판은 다 쓴 뒤에 나누고, 쓰는 동안에는 자판 색 상자에 담아 보여 준다.
        if m.style == 5 { m.style = 2; m.color = CGColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1) }
        // 한 줄이면 어디에 맞춰도 같다. 조합 중인 글자가 흔들리지 않게 여러 줄일 때만 맞춘다.
        if m.wrap == 0, !m.text.contains("\n") { m.align = 0 }
        let t = transform, k = t.a, box = m.textBox, pad = m.boxPad
        f.style(m.inked(editor.drawing.tone), zoom: k)
        let width = m.wrap > 0 ? m.wrap * k : max(f.placeholderWidth, box.width * k + m.fontSize * k)
        let top = (m.start.y + m.face.ascender) * k + t.ty
        let height = m.lineHeight * k * CGFloat(m.lines.count) + 4
        let spare = m.wrap > 0 ? 0 : width - (box.width - pad * 2) * k
        let frame = CGRect(x: m.start.x * k + t.tx - spare * CGFloat(m.align) / 2, y: top - height + f.lift, width: width, height: height)
        if f.frame != frame { f.frame = frame }
        f.box = m.style == 2 ? CGRect(x: spare * CGFloat(m.align) / 2 - pad * k, y: 4 - m.fontSize * 0.14 * k, width: (f.string.isEmpty && m.wrap == 0 ? f.placeholderWidth : (box.width - pad * 2) * k) + pad * 2 * k, height: box.height * k) : nil
        f.needsDisplay = true
    }
    func textDidChange(_ notification: Notification) { placeField(); needsDisplay = true }
    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            // Return은 마치기, ⇧Return과 ⌥Return은 줄바꿈.
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil); return true }
            fallthrough
        case #selector(NSResponder.cancelOperation(_:)):
            if selector == #selector(NSResponder.cancelOperation(_:)), editor.popup.close() { return true }
            commitText(select: true)
            window?.makeFirstResponder(self)
            return true
        default: return false
        }
    }

    /// select면 마친 글을 골라 둔다. 바로 옮기거나 크기를 바꿀 수 있다.
    func commitText(select: Bool = false) {
        guard let f = field else { return }
        let text = f.string.trimmingCharacters(in: .newlines), empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var new = writing
        new.text = text
        field = nil; textFrom = nil; textWrap = 0
        f.delegate = nil
        f.removeFromSuperview()
        needsDisplay = true
        if let id = editing {
            editing = nil
            let first = seed
            seed = nil
            guard let old = editor.drawing.marks.first(where: { $0.id == id }) else { return }
            if let first, first == old, first.text == text {
                editor.drawing.marks.removeAll { $0.id == id }
                editor.dropCheckpointIfUnchanged()
                editor.selected = nil
                return
            }
            guard old.text != text else { return }
            if first == nil { editor.checkpoint() }   // 고치기 시작한 때로 한 번에 되돌아간다.
            if empty, old.patch != nil { update(id) { $0.text = "" } } else if empty { editor.drawing.marks.removeAll { $0.id == id }; editor.selected = nil } else { update(id) { $0.text = text } }
            return
        }
        guard !empty else { return }
        editor.checkpoint()
        editor.drawing.marks.append(new)
        if select { editor.selected = new.id }
    }
}

/// 그림 위에서 바로 쓰는 입력 칸. 여러 줄을 쓸 수 있고 상자 모양이면 상자도 그린다.
final class TextEntry: NSTextView {
    /// 쓰던 글만 되돌린다. 창의 것을 함께 쓰면 사라진 글 칸의 일까지 되돌리려 한다.
    private let steps = UndoManager()
    override var undoManager: UndoManager? { steps }
    var hint = ""
    private var held = false
    /// 방금 누른 이미지 속 글로 열렸는지. 이어진 두 번째 클릭은 골라 둔 낱말을 흩뜨리지 않는다.
    var fresh = false
    /// 이미지 속 글을 찾으면 그 글로 바뀔 수 있으니 안내 글을 잠깐 늦춘다.
    func hold() {
        held = true
        Moment.after(NSEvent.doubleClickInterval) { [weak self] in self?.held = false; self?.needsDisplay = true }
    }
    /// 비어 있는 칸을 다시 누른 것은 아래에 있는 글을 더블클릭한 것이다.
    override func mouseDown(with event: NSEvent) {
        if fresh, event.clickCount > 1 { return }
        fresh = false
        if string.isEmpty, event.clickCount == 2, let below = superview { below.mouseDown(with: event) } else { super.mouseDown(with: event) }
    }
    var box: CGRect?
    private var boxColor = NSColor.clear
    /// 줄 높이를 고정하면 글자가 위아래로 밀리는 만큼.
    private(set) var lift: CGFloat = 0
    private var hintAttributes: [NSAttributedString.Key: Any] = [:]
    var placeholderWidth: CGFloat { NSAttributedString(string: hint, attributes: hintAttributes).size().width + 6 }

    func setUp() {
        isRichText = false; importsGraphics = false; drawsBackground = false; focusRingType = .none
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false
        isContinuousSpellCheckingEnabled = false; isAutomaticSpellingCorrectionEnabled = false
        isVerticallyResizable = false; isHorizontallyResizable = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        clipsToBounds = false; allowsUndo = true
        setAccessibilityLabel(L("텍스트"))
    }
    @MainActor func style(_ m: Mark, zoom k: CGFloat) {
        let size = m.fontSize * k, face = Mark.font(m.font, size, m.heft), line = m.lineHeight * k
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line; paragraph.maximumLineHeight = line
        paragraph.alignment = [.left, .center, .right][m.align]
        let color = NSColor(cgColor: m.ink) ?? .red
        // 남는 높이는 줄 위쪽에 붙는다.
        lift = line - (face.ascender - face.descender)
        boxColor = NSColor(cgColor: m.color) ?? .red
        hintAttributes = [.font: face, .foregroundColor: color.withAlphaComponent(0.45), .paragraphStyle: paragraph]
        guard font != face || textColor != color || defaultParagraphStyle != paragraph else { return }
        defaultParagraphStyle = paragraph
        insertionPointColor = color
        var all: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: color, .paragraphStyle: paragraph]
        if m.plump > 0 { all[.strokeWidth] = -m.plump * 100 }
        typingAttributes = all
        // 한글을 조합하는 중에는 글자를 건드리지 않는다.
        if !hasMarkedText() { textStorage?.setAttributes(all, range: NSRange(location: 0, length: textStorage?.length ?? 0)) }
    }
    override func draw(_ dirtyRect: NSRect) {
        if let box {
            // 뷰는 위쪽이 0이라 상자를 뒤집어 놓는다.
            let r = CGRect(x: box.minX, y: bounds.height - box.maxY, width: box.width, height: box.height), c = min(r.height / 2, (font?.pointSize ?? 0) * 0.28)
            boxColor.setFill()
            NSBezierPath(roundedRect: r, xRadius: c, yRadius: c).fill()
        }
        super.draw(dirtyRect)
        if string.isEmpty, !held, !hasMarkedText() { NSAttributedString(string: hint, attributes: hintAttributes).draw(in: CGRect(x: 0, y: 0, width: max(bounds.width, placeholderWidth), height: bounds.height)) }
    }
}
