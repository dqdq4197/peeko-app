import AppKit
import SwiftUI

/// 모양을 고르는 칸의 그림. 고른 방식대로 '항상'이면 포인터 둘레의 모양을, '클릭할 때'면 물결을 그린다. 평소에는 멈춰 있고, 마우스를 올리면 녹화와 똑같이 움직이고 누르는 모습을 보여 준다.
struct PointerThumb: View {
    let shape: PointerStyle.Shape, tint: PointerStyle.Tint
    var mode = PointerStyle.Mode.always
    var zoom: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        PointerStage(style: PointerStyle(mode: mode, shape: shape, tint: tint, size: .small), still: still, zoom: zoom, thumb: true).accessibilityHidden(true)
    }
}

/// 색을 고르는 동그라미 한 줄.
struct PointerTints: View {
    let selected: PointerStyle.Tint, ring: Color
    let pick: (PointerStyle.Tint) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(PointerStyle.Tint.allCases, id: \.self) { t in
                Button { pick(t) } label: {
                    Circle().fill(Color(cgColor: t.color)).overlay { Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5) }.frame(width: 16, height: 16)
                        .padding(4).overlay { Circle().strokeBorder(ring, lineWidth: 2).scaleEffect(t == selected ? 1 : 0.7).opacity(t == selected ? 1 : 0) }
                        .contentShape(Circle())
                }
                .buttonStyle(BarButtonStyle(fill: 0, tint: .clear))
                .help(t.title).accessibilityLabel(t.title).accessibilityAddTraits(t == selected ? .isSelected : [])
            }
        }.animation(.snappy(duration: 0.2), value: selected)
    }
}

/// 고른 모양을 그 자리에서 써 보는 작은 무대. 마우스를 올리면 따라오고, 비켜 있으면 혼자 움직이며 보여 준다.
struct PointerStage: NSViewRepresentable {
    let style: PointerStyle
    var still = false, zoom: CGFloat = 1, thumb = false
    func makeNSView(context: Context) -> Stage { let v = Stage(zoom: zoom, thumb: thumb); v.still = still; v.style = style; return v }
    func updateNSView(_ v: Stage, context: Context) { v.still = still; if v.style != style { v.style = style } }

    final class Stage: NSView {
        var still = false
        var style = PointerStyle() { didSet { rebuild() } }
        private(set) var mark: PointerMark?
        private let arrow = CALayer(), world = CALayer()
        private let zoom: CGFloat, thumb: Bool
        /// 줄여 그리는 만큼 넓게 본 크기.
        private var room: CGRect { CGRect(x: 0, y: 0, width: bounds.width / zoom, height: bounds.height / zoom) }
        var playing: Bool { show != nil }
        private var show: Task<Void, Never>?
        private(set) var hovering = false

        init(zoom: CGFloat = 1, thumb: Bool = false) {
            self.zoom = zoom; self.thumb = thumb
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            let c = NSCursor.arrow, size = c.image.size
            arrow.contents = c.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            arrow.bounds = CGRect(origin: .zero, size: size)
            arrow.anchorPoint = CGPoint(x: c.hotSpot.x / size.width, y: 1 - c.hotSpot.y / size.height)
            arrow.contentsGravity = .resizeAspect
            world.anchorPoint = .zero
            world.transform = CATransform3DMakeScale(zoom, zoom, 1)
            world.addSublayer(arrow)
            layer?.addSublayer(world)
            guard !thumb else { return }
            setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("포인터 미리보기")
        }
        required init?(coder: NSCoder) { fatalError() }

        private func rebuild() {
            let at = mark?.spot
            mark?.layer.removeFromSuperlayer(); mark = nil
            if style.mode != .off {
                let m = PointerMark(style: style)
                world.insertSublayer(m.layer, below: arrow)
                mark = m
                if let at { m.move(to: at) }
            }
            // 바꾼 모양을 바로 볼 수 있게 처음부터 다시 보여 준다.
            if thumb { hovering ? play() : rest() } else if !hovering { play() }
        }
        override func layout() { super.layout(); if thumb { if !hovering { rest() } } else if show == nil, !hovering { play() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { stop() } else if thumb { rest() } else if !hovering { play() } }
        /// 단추 위에 얹힌 그림이라 누르는 것은 단추가 받는다.
        override func hitTest(_ point: NSPoint) -> NSView? { thumb ? nil : super.hitTest(point) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, thumb ? .activeAlways : .activeInActiveApp, .inVisibleRect], owner: self))
        }
        private func stop() { show?.cancel(); show = nil }

        private func put(_ p: CGPoint, over t: TimeInterval) {
            CATransaction.begin()
            if t > 0 { CATransaction.setAnimationDuration(t); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)) } else { CATransaction.setDisableActions(true) }
            arrow.position = p
            CATransaction.commit()
            mark?.move(to: p, over: t)
        }
        /// 가운데에 멈춰 선다.
        private func rest(over t: TimeInterval = 0) {
            stop(); mark?.up()
            guard bounds.width > 0 else { return }
            let middle = CGPoint(x: room.midX, y: room.midY)
            put(middle, over: t)
            if style.mode == .click { mark?.freeze(at: middle) }
        }
        /// 두 곳을 오가며 누른다.
        private func play() {
            stop()
            guard window != nil, bounds.width > 40 else { return }
            // 움직이지 않을 때도 포인터만 남지 않게 멈춘 물결을 그려 둔다.
            if still { arrow.isHidden = false; rest(); return }
            arrow.isHidden = false
            mark?.thaw()
            let far = min(90, room.width * (thumb ? 0.2 : 0.28)), a = CGPoint(x: room.midX - far, y: room.midY - (thumb ? 5 : 10)), b = CGPoint(x: room.midX + far, y: room.midY + (thumb ? 6 : 14))
            // 썸네일은 올리자마자 멈춰 있던 자리에서 움직이기 시작한다.
            if !thumb { put(a, over: 0) }
            let quick = thumb, move = quick ? 0.45 : 0.8, wait = quick ? 520 : 1000, pause = quick ? 480 : 1100
            show = Task { [weak self] in
                func nap(_ ms: Int) async -> Bool { (try? await Task.sleep(for: .milliseconds(ms))) != nil }
                if !quick { guard await nap(500) else { return } }
                while !Task.isCancelled {
                    for p in [b, a] {
                        guard let self else { return }
                        // 창이 가려져 있으면 쉰다.
                        while !quick, self.window?.occlusionState.contains(.visible) != true { guard await nap(500) else { return } }
                        self.put(p, over: move)
                        guard await nap(wait) else { return }
                        self.mark?.down(at: p)
                        guard await nap(170) else { return }
                        self.mark?.up()
                        guard await nap(pause) else { return }
                    }
                }
            }
        }
        private func at(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        override func mouseEntered(with e: NSEvent) { hovering = true; if thumb { play(); return }; stop(); mark?.up(); arrow.isHidden = true; mark?.thaw(); mark?.move(to: at(e)) }
        override func mouseMoved(with e: NSEvent) { if hovering, !thumb { mark?.move(to: at(e)) } }
        override func mouseExited(with e: NSEvent) { hovering = false; if thumb { rest(over: 0.3); return }; mark?.up(); play() }
        override func mouseDown(with e: NSEvent) { mark?.down(at: at(e)) }
        override func rightMouseDown(with e: NSEvent) { mark?.down(at: at(e), right: true) }
        override func mouseDragged(with e: NSEvent) { mark?.move(to: at(e)) }
        override func rightMouseDragged(with e: NSEvent) { mark?.move(to: at(e)) }
        override func mouseUp(with e: NSEvent) { mark?.up() }
        override func rightMouseUp(with e: NSEvent) { mark?.up() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// 설정 창의 포인터 강조 칸.
struct PointerSettings: View {
    var defaults = UserDefaults.standard
    @LocalState private var style: PointerStyle
    @Environment(\.accessibilityReduceMotion) private var still
    init(defaults: UserDefaults = .standard) { self.defaults = defaults; _style = LocalState(wrappedValue: PointerStyle.load(defaults)) }

    private func set(_ change: (inout PointerStyle) -> Void) {
        var s = style
        change(&s)
        s.save(defaults)
        withAnimation(still ? nil : .snappy(duration: 0.25)) { style = s }
    }
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                PointerStage(style: style, still: still).frame(height: 120).frame(maxWidth: .infinity)
                    .background { LinearGradient(stops: [.init(color: Color(white: 0.97), location: 0.5), .init(color: Color(white: 0.17), location: 0.5)], startPoint: .leading, endPoint: .trailing) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)) }
                if style.mode != .off {
                    HStack(spacing: 12) {
                        ForEach(PointerStyle.Shape.allCases, id: \.self) { s in
                            PictureChoice(title: s.title, note: "포인터 모양", on: s == style.shape) { set { $0.shape = s } } picture: { PointerThumb(shape: s, tint: style.tint, mode: style.mode).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                        }
                    }.transition(.opacity)
                }
            }.padding(.vertical, 4)
            Picker("포인터 강조", selection: Binding(get: { style.mode }, set: { m in set { $0.mode = m } })) {
                ForEach(PointerStyle.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if style.mode != .off {
                LabeledContent("색") { PointerTints(selected: style.tint, ring: .accentColor) { t in set { $0.tint = t } } }
                Picker("크기", selection: Binding(get: { style.size }, set: { z in set { $0.size = z } })) {
                    ForEach(PointerStyle.Size.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
            }
        } header: { Text("포인터") } footer: {
            Text("미리보기에 마우스를 올리고 눌러 보세요. 모양 칸은 올리기만 해도 움직입니다. 오른쪽 클릭은 물결이 두 번 퍼집니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        // 녹화 막대에서 바꾼 것도 바로 따라온다.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            let now = PointerStyle.load(defaults)
            if now != style { style = now }
        }
    }
}
