import AVFoundation
import AppKit
import SwiftUI

/// 시간 줄에서 때와 자리를 바꾸는 자. 때는 이은 때다. 줄마다 같은 자를 써야 위아래가 맞는다.
struct Ruler: Equatable {
    let width: CGFloat, grip: CGFloat, per: Double, lead: Double
    func x(_ u: Double) -> CGFloat { grip + CGFloat((u - lead) / per) }
    func u(_ x: CGFloat) -> Double { lead + Double(x - grip) * per }
    /// 화면 밖으로 길게 나간 칸은 보이는 만큼만 그린다. 이름은 보이는 부분의 가운데에 남는다.
    static let spill: CGFloat = 16
    func cut(_ a: CGFloat, _ b: CGFloat) -> (x: CGFloat, w: CGFloat)? {
        guard b > -Self.spill, a < width + Self.spill else { return nil }
        let l = max(a, -Self.spill), r = min(b, width + Self.spill)
        return (l, r - l)
    }
    func shows(_ u: Double) -> Bool { let p = x(u); return p >= grip - 1 && p <= width - grip + 1 }
}

/// 시간 줄을 얼마나 늘려 어디부터 보는지. 저장되는 영상과는 상관없다.
struct Reach: Equatable {
    var scale = 1.0, lead = 0.0
    var stretched: Bool { scale > 1.001 }
}

extension MovieModel {
    static let grip = MovieTimeline.grip
    /// 줄에 다 담을 길이. 장면을 멈춰 원본보다 길어지면 그만큼 촘촘해진다.
    fileprivate var whole: Double { max(duration, reel.total) }
    fileprivate func span(_ width: CGFloat) -> Double { Double(max(1, width - Self.grip * 2)) }
    /// 가장 많이 늘리면 1초가 240pt쯤 된다. 짧은 영상도 여덟 배까지는 늘어난다.
    func furthest(_ width: CGFloat) -> Double { max(8, whole * 240 / span(width)) }
    /// 볼 수 있는 가장 뒤의 시작. 지워서 짧아졌으면 빈 곳까지 밀리지 않는다.
    fileprivate func lastLead(_ scale: Double) -> Double { max(0, reel.total - whole / scale) }
    func ruler(_ width: CGFloat) -> Ruler {
        let s = max(1, reach.scale)
        return Ruler(width: width, grip: Self.grip, per: whole / s / span(width), lead: min(lastLead(s), max(0, reach.lead)))
    }
    /// 가리킨 곳의 때를 제자리에 둔 채 늘리거나 줄인다.
    func stretch(to scale: Double, at x: CGFloat, _ width: CGFloat) {
        let r = ruler(width), u = r.u(x)
        var s = min(furthest(width), max(1, scale))
        if s < 1.02 { s = 1 }
        reach = Reach(scale: s, lead: min(lastLead(s), max(0, u - Double(x - Self.grip) * whole / s / span(width))))
        sharpen(width)
    }
    /// 단추와 단축키. 재생선이 보이면 재생선을, 아니면 가운데를 붙잡는다.
    func stretch(by k: Double, _ width: CGFloat) {
        let r = ruler(width), u = reel.joined(time)
        stretch(to: reach.scale * k, at: r.shows(u) ? r.x(u) : width / 2, width)
    }
    /// 옆으로 민다. 실제로 움직인 폭을 돌려준다.
    @discardableResult func slide(_ dx: CGFloat, _ width: CGFloat) -> CGFloat {
        let r = ruler(width), to = min(lastLead(max(1, reach.scale)), max(0, r.lead + Double(dx) * r.per))
        if to != reach.lead { reach.lead = to; sharpen(width) }
        return CGFloat((to - r.lead) / r.per)
    }
    /// 그때가 보이지 않으면 가운데로 데려온다.
    func reveal(_ u: Double, _ width: CGFloat) {
        let r = ruler(width)
        if reach.stretched, !r.shows(u) { slide(r.x(u) - width / 2, width) }
    }
    /// 재생하는 동안에는 재생선이 4분의 3을(거꾸로 가면 4분의 1을) 넘지 않게 줄이 흐른다. 다른 곳을 보려고 밀어 두었으면 쫓아가지 않는다.
    func chase(_ old: Double, _ new: Double, _ width: CGFloat) {
        let asked = sought; sought = false
        guard reach.stretched, !tow.held else { return }
        let r = ruler(width), u = reel.joined(new)
        if playing, !seeking {
            // 이미 4분의 3을 넘은 곳에서 재생하면 한 번에 당기지 않고, 흐르면서 조금씩 돌아온다.
            let was = r.x(reel.joined(old)), room = CGFloat(span(width)), edge = gait < 0 ? min(Self.grip + room * 0.25, was + 2) : max(Self.grip + room * 0.75, was - 2)
            if r.shows(reel.joined(old)), gait < 0 ? r.x(u) < edge : r.x(u) > edge { slide(r.x(u) - edge, width) }
        // 멈춘 뒤에 재생기가 때를 바로잡는 것은 옮긴 것으로 치지 않는다. Mac이 바쁘면 꽤 늦게, 크게 바뀌어 온다.
        } else if asked, !r.shows(u), abs(new - old) > 0.05 { withAnimation(Motion.still ? nil : .snappy(duration: 0.28)) { reveal(u, width) } }
    }

    // MARK: 끌면서 밀기

    /// 끄는 중에 양 끝에 닿으면 줄이 스스로 흐른다. again은 흐른 만큼 끌기를 다시 셈한다.
    func pull(_ x: CGFloat, moved: CGFloat, _ width: CGFloat, again: @escaping () -> Void) {
        tow.held = true
        let near: CGFloat = 26, right = x - (width - near), left = near - x
        let speed: CGFloat = !reach.stretched || abs(moved) <= 3 ? 0 : right > 0 && moved > 0 ? min(1.6, right / near) : left > 0 && moved < 0 ? -min(1.6, left / near) : 0
        tow.run(speed) { [weak self] step in
            guard let self else { return false }
            let d = self.slide(step, width)
            guard abs(d) > 0.01 else { return false }
            self.tow.slid += d; again(); return true
        }
    }
    func letGo() { tow.run(0) { _ in false }; tow.held = false; tow.slid = 0; if grasp != nil { grasp = nil } }

    // MARK: 늘렸을 때의 썸네일

    /// 줄 전체를 나눈 칸의 수. 한 칸이 늘 58~116pt가 되게 두 배씩 늘린다.
    var cells: Int { 12 << max(0, Int(log2(max(1, reach.scale)).rounded(.down))) }
    /// 그 칸의 그림. 아직 없으면 더 성긴 그림을 대신 쓴다.
    func thumb(_ i: Int, of n: Int) -> CGImage? { thumb(at: (Double(i) + 0.5) * duration / Double(n), of: n) }
    /// 그때의 그림. 칸의 가운데가 다른 영상에 들어 있으면 그 칸의 그림은 쓰지 않는다.
    func thumb(at t: Double, of n: Int) -> CGImage? {
        let here = stock.index(at: t)
        var n = n
        while n > 12 {
            let i = min(n - 1, Int(t / duration * Double(n)))
            if let c = closeups[n]?[i], stock.index(at: (Double(i) + 0.5) * duration / Double(n)) == here { return dressed(c, here) }
            n /= 2
        }
        let p = place(of: t); guard let all = strips[p.piece.url], !all.isEmpty else { return nil }
        let k = min(11, max(0, Int(p.time / p.piece.seconds * 12)))
        return k < all.count ? dressed(all[k], here) : nil
    }
    /// 잘라 낸 화면은 그림에서도 자른다. 모양이 다른 영상은 그대로 보인다.
    func dressed(_ c: CGImage, _ i: Int) -> CGImage? { basis.seats[i] == .unit ? cropped(c) : c }
    /// 보이는 곳의 그림을 읽는다. 이어서 늘리거나 미는 동안에는 마지막 자리만 읽는다.
    func sharpen(_ width: CGFloat) {
        sharpening?.cancel()
        let n = cells
        guard n > 12, !closed else { return }
        sharpening = Task { [weak self] in
            try? await Moment.wait(0.09)
            guard !Task.isCancelled, let self else { return }
            let r = self.ruler(width), step = self.duration / Double(n)
            var want: [Int] = []
            for run in self.reel.runs {
                let a = max(self.reel.joined(run.start), r.u(0)), b = min(self.reel.joined(run.start) + run.length, r.u(width))
                guard a < b else { continue }
                // 빨리 감은 조각은 그림 사이가 그만큼 벌어진다.
                let at = self.reel.joined(run.start), wide = step * run.rate
                let k0 = Int(((run.start + (a - at) * run.rate) / wide).rounded(.down)), k1 = Int(((run.start + (b - at) * run.rate) / wide).rounded(.down))
                for k in k0...max(k0, k1) { want.append(MovieTimeline.cell(k, wide, run, self.duration, n)) }
            }
            if (self.closeups.values.reduce(0) { $0 + $1.count }) > 600 { self.closeups = self.closeups.filter { $0.key == n && $0.value.count < 400 } }
            var open: [URL: AVAssetImageGenerator] = [:]
            func reader(_ p: Piece) -> AVAssetImageGenerator {
                if let g = open[p.url] { return g }
                let g = AVAssetImageGenerator(asset: p.asset), near = CMTime(seconds: step / 3, preferredTimescale: 600)
                g.appliesPreferredTrackTransform = true
                g.maximumSize = CGSize(width: 240, height: 120)
                g.requestedTimeToleranceBefore = near; g.requestedTimeToleranceAfter = near
                open[p.url] = g; return g
            }
            let stock = self.stock
            for i in want where self.closeups[n]?[i] == nil {
                let p = self.place(of: (Double(i) + 0.5) * step)
                let image = try? await reader(p.piece).image(at: CMTime(seconds: p.time, preferredTimescale: 600)).image
                guard self.stock == stock else { return }
                guard !Task.isCancelled, !self.closed else { return }
                if let image { self.closeups[n, default: [:]][i] = image }
            }
        }
    }
}

/// 양 끝에서 줄을 흐르게 하는 시계.
@MainActor
final class Tow {
    var held = false, slid: CGFloat = 0
    private var timer: Moment.Rhythm?, speed: CGFloat = 0, last = 0.0, step: ((CGFloat) -> Bool)?
    func run(_ s: CGFloat, _ move: @escaping (CGFloat) -> Bool) {
        speed = s; step = move
        guard s != 0 else { timer?.invalidate(); timer = nil; step = nil; return }
        guard timer == nil else { return }
        last = Moment.now
        timer = Moment.every(1 / 60) { [weak self] in self?.tick(Moment.now) }
    }
    /// 가장자리에 깊이 들어갈수록 빠르다. Mac이 바빠 시계가 늦게 울려도 지난 시간만큼 흘러 빠르기가 같다. 오래 멈췄다 이어지면 훌쩍 뛰지 않게 조금만 간다.
    func tick(_ now: Double) {
        guard let step else { return }
        let by = Self.shift(speed, now - last); last = now
        if !step(by) { timer?.invalidate(); timer = nil }
    }
    /// 그동안 흐르는 거리(pt). 끝까지 들어가면 1초에 540pt다.
    static func shift(_ speed: CGFloat, _ gone: Double) -> CGFloat { speed * 540 * CGFloat(min(0.25, max(0, gone))) }
}

/// 시간 줄 위에서 두 손가락을 벌리고 미는 것을 받는다. 누르는 것은 그대로 아래로 보낸다.
struct StripGestures: NSViewRepresentable {
    let model: MovieModel
    func makeNSView(context: Context) -> Pad { let v = Pad(); v.model = model; return v }
    func updateNSView(_ v: Pad, context: Context) { v.model = model }

    @MainActor
    final class Pad: NSView {
        weak var model: MovieModel?
        private var monitor: Any?
        private var gliding = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var isFlipped: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] e in
                MainActor.assumeIsolated { self?.take(e) == true } ? nil : e
            }
        }
        /// 우리 일이면 true. 관성으로 흐르는 동안에는 포인터가 벗어나도 이어 간다.
        func take(_ e: NSEvent, at spot: CGPoint? = nil) -> Bool {
            guard let model, let window, e.window === window, model.progress == nil else { return false }
            let p = convert(spot ?? e.locationInWindow, from: nil), inside = bounds.contains(p)
            switch e.type {
            case .magnify:
                guard inside else { return false }
                model.stretch(to: model.reach.scale * (1 + Double(e.magnification)), at: p.x, bounds.width); return true
            case .smartMagnify:
                guard inside else { return false }
                MovieModel.glide { model.stretch(to: model.reach.stretched ? 1 : 4, at: p.x, self.bounds.width) }; return true
            case .scrollWheel:
                if e.momentumPhase == [] { gliding = inside }
                guard gliding else { return false }
                return scroll(e.scrollingDeltaX, e.scrollingDeltaY, fine: e.hasPreciseScrollingDeltas, zooms: !e.modifierFlags.isDisjoint(with: [.command, .option]), at: p.x)
            default: return false
            }
        }
        /// ⌘나 ⌥를 누르고 굴리면 늘어난다. 마우스 휠은 위아래로 굴려도 옆으로 민다.
        @discardableResult func scroll(_ dx: CGFloat, _ dy: CGFloat, fine: Bool, zooms: Bool, at x: CGFloat) -> Bool {
            guard let model else { return false }
            if zooms { model.stretch(to: model.reach.scale * exp(Double(dy) * (fine ? 0.01 : 0.12)), at: x, bounds.width); return true }
            guard model.reach.stretched else { return false }
            let d = abs(dx) >= abs(dy) ? dx : dy
            model.slide(-d * (fine ? 1 : 14), bounds.width); return true
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

extension MovieModel {
    static func glide(_ run: () -> Void) { withAnimation(Motion.still ? nil : .snappy(duration: 0.26), run) }
    /// 화면에 보이는 시간 줄의 너비.
    var stripWidth: CGFloat { max(Self.grip * 2 + 1, strip.width) }
    func stretchMore() { Self.glide { stretch(by: 2, stripWidth) } }
    func stretchLess() { Self.glide { stretch(by: 0.5, stripWidth) } }
    func stretchNone() { Self.glide { stretch(to: 1, at: 0, stripWidth) } }
}

/// 시간 줄 아래의 자리. 늘렸을 때만 보는 구간 막대가 나온다. 자리는 늘 비워 두어 늘려도 위의 것이 움직이지 않는다.
struct StripFoot: View {
    let model: MovieModel
    static let height: CGFloat = 30
    var body: some View { StripRail(model: model).padding(.horizontal, MovieModel.grip).frame(height: Self.height).disabled(model.progress != nil) }
}

/// 보는 구간 막대의 자. 막대의 폭과 보이는 길이를 서로 바꾼다.
struct RailSpan: Equatable {
    /// 막대가 놓이는 폭, 영상 전체, 가장 많이 늘렸을 때 보이는 길이, 지금 보이는 처음과 길이.
    let width: CGFloat, total: Double, least: Double, lead: Double, seen: Double
    /// 아무리 늘려도 잡을 수 있는 폭. 짧은 영상에서는 실제 비율과 같다.
    var low: CGFloat { min(width, max(34, width * CGFloat(least / max(0.001, total)))) }
    /// 손을 따라오도록 폭과 길이는 늘 같은 비율로 바뀐다.
    func own(_ seen: Double) -> CGFloat { low + (width - low) * CGFloat(min(1, max(0, (seen - least) / max(0.001, total - least)))) }
    func seen(_ own: CGFloat) -> Double { least + (total - least) * Double(min(1, max(0, (own - low) / max(1, width - low)))) }
    var own: CGFloat { own(seen) }
    var x: CGFloat { (width - own) * CGFloat(min(1, max(0, lead / max(0.001, total - seen)))) }
    /// 그때의 자리. 보이는 때는 늘 막대 안에, 보이지 않는 때는 막대 밖에 온다.
    func place(_ u: Double) -> CGFloat {
        let end = lead + seen
        if u < lead { return x * CGFloat(max(0, u) / lead) }
        if u <= end { return x + own * CGFloat((u - lead) / max(0.001, seen)) }
        return x + own + (width - x - own) * CGFloat(min(1, (u - end) / max(0.001, total - end)))
    }
    enum Part { case left, body, right }
    /// 잡은 곳. 끝은 막대 밖으로 조금 벗어나도 잡히고, 가운데는 늘 남는다.
    func part(_ p: CGFloat) -> Part? {
        let out: CGFloat = 6, edge = min(11, own * 0.3)
        guard p >= x - out, p <= x + own + out else { return nil }
        return p < x + edge ? .left : p > x + own - edge ? .right : .body
    }
}

extension MovieModel {
    func rail(_ width: CGFloat) -> RailSpan {
        let r = ruler(stripWidth), s = whole / furthest(stripWidth)
        return RailSpan(width: max(1, width), total: max(0.001, reel.total), least: s, lead: r.lead, seen: r.per * span(stripWidth))
    }
    /// 보이는 길이와 처음을 한꺼번에 정한다. 다 보이면 늘리지 않은 것과 같다.
    func look(from lead: Double, seen: Double) {
        let s = seen >= reel.total * 0.985 ? 1 : min(furthest(stripWidth), max(1, whole / max(0.001, seen)))
        let to = Reach(scale: s, lead: min(lastLead(s), max(0, lead)))
        if reach != to { reach = to; sharpen(stripWidth) }
    }
    /// 단추 하나로 자세히 본다. 세 배로 늘리되, 긴 영상은 30초쯤만 보이게 한다.
    func stretchIn() { Self.glide { stretch(by: max(3, whole / 30) / max(1, reach.scale), stripWidth) } }
}

/// 늘렸을 때 나오는 보는 구간 막대. 가운데를 끌면 옮겨 가고, 양 끝을 당기면 더 크게, 더 넓게 보인다.
struct StripRail: View {
    let model: MovieModel
    @LocalState private var held: (part: RailSpan.Part, was: RailSpan, moved: Bool)?
    @LocalState private var over: RailSpan.Part?
    @Still private var still
    var body: some View {
        GeometryReader { g in
            let r = model.rail(g.size.width), part = held?.part ?? over, sizing = part == .left || part == .right
            // 끝까지 넓혀 전체가 되어도 놓을 때까지는 남아 있어야 되돌릴 수 있다.
            if model.reach.stretched || held != nil {
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.08)).frame(height: 10)
                    ForEach(model.joinedZooms) { z in
                        let a = r.place(z.start), b = r.place(z.end)
                        Capsule().fill(Color.zoom.opacity(0.45)).frame(width: max(3, b - a), height: 3).offset(x: a)
                    }
                    Capsule().fill(sizing ? Color.accentColor.opacity(0.22) : .primary.opacity(part == .body ? 0.26 : 0.16))
                        .overlay { Capsule().strokeBorder(sizing ? Color.accentColor : .primary.opacity(part == .body ? 0.6 : 0.42), lineWidth: 1.5) }
                        .overlay { HStack { grip(part == .left, sizing); Spacer(minLength: 0); grip(part == .right, sizing) }.padding(.horizontal, 5) }
                        .frame(width: r.own, height: 14).offset(x: r.x)
                    // 지금 재생 위치. 보이는 곳 밖에 있어도 어느 쪽인지 알 수 있다.
                    Own { Capsule().fill(.primary).frame(width: 2, height: 16).offset(x: r.place(model.reel.joined(model.time)) - 1) }
                }
                .frame(width: g.size.width, height: StripFoot.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, r) }.onEnded { v in held = nil; point(r.part(v.location.x)) })
                .onContinuousHover { p in if held == nil { if case let .active(at) = p { point(r.part(at.x)) } else { point(nil) } } }
                .onDisappear { if over != nil { point(nil) } }
                .animation(.easeOut(duration: 0.12), value: part).transition(.opacity)
                .help("가운데를 끌면 옆으로 옮기고, 양 끝을 당기면 더 크게 또는 더 넓게 봅니다")
                .accessibilityElement(children: .ignore).accessibilityLabel("시간 줄에서 보이는 곳").accessibilityValue(ZoomLane.name(model.reach.scale))
                .accessibilityAdjustableAction { $0 == .increment ? model.stretchMore() : model.stretchLess() }
            }
        }
        .frame(height: StripFoot.height).animation(still ? nil : .easeOut(duration: 0.16), value: model.reach.stretched)
    }
    private func grip(_ on: Bool, _ sizing: Bool) -> some View { Capsule().fill(sizing ? Color.accentColor : .primary.opacity(0.55)).frame(width: on ? 3 : 2.5, height: 7) }
    private func point(_ p: RailSpan.Part?) {
        over = p
        switch p { case .left, .right: NSCursor.resizeLeftRight.set(); case .body: NSCursor.openHand.set(); case nil: NSCursor.arrow.set() }
    }
    private func drag(_ v: DragGesture.Value, _ now: RailSpan) {
        if held == nil {
            var was = now
            let part = now.part(v.startLocation.x) ?? .body
            // 막대 밖을 누르면 그곳을 가운데로 데려온 뒤 이어서 끈다.
            if now.part(v.startLocation.x) == nil {
                let room = max(0, now.total - now.seen), x = min(now.width - now.own, max(0, v.startLocation.x - now.own / 2))
                was = RailSpan(width: now.width, total: now.total, least: now.least, lead: room * Double(x / max(1, now.width - now.own)), seen: now.seen)
                MovieModel.glide { model.look(from: was.lead, seen: was.seen) }
            }
            held = (part, was, false)
            if part == .body { NSCursor.closedHand.set() }
        }
        // 처음 자리로 되돌아온 것도 움직인 것이다.
        if v.translation.width != 0 { held?.moved = true }
        guard let held, held.moved else { return }
        let w = held.was, d = v.translation.width
        switch held.part {
        case .body:
            model.look(from: w.lead + Double(d / max(1, w.width - w.own)) * (w.total - w.seen), seen: w.seen)
        case .left, .right:
            // 반대쪽 끝은 제자리에 둔다.
            let far = held.part == .right ? w.x : w.x + w.own
            let own = held.part == .right ? min(w.width - far, max(w.low, w.own + d)) : min(far, max(w.low, w.own - d))
            let x = held.part == .right ? far : far - own, seen = w.seen(own)
            model.look(from: Double(x / max(1, w.width - own)) * (w.total - seen), seen: seen)
        }
    }
}

/// + 아래의 단추. 한 번 누르면 자세히, 다시 누르면 전체를 본다.
struct StretchButton: View {
    let model: MovieModel
    /// 아래에 줄이 없으면 자리가 낮다.
    static func height(_ low: Bool) -> CGFloat { low ? 30 : FoldButton.height }
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        let on = model.reach.stretched, tint = on ? Color.accentColor : .primary, low = model.lanes.isEmpty
        Button { on ? model.stretchNone() : model.stretchIn() } label: {
            VStack(spacing: low ? 1 : 3) {
                Image(systemName: on ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.line.vertical.and.arrow.right").font(.system(size: 11, weight: .bold)).frame(height: 10)
                    .contentTransition(still ? .identity : .opacity)
                Text(on ? "전체" : "늘리기").font(.system(size: 10, weight: .semibold)).fixedSize().contentTransition(still ? .identity : .opacity)
            }
            .foregroundStyle(tint.opacity(on ? 1 : over ? 0.95 : 0.68)).frame(width: PlayButton.width, height: Self.height(low))
            .background(tint.opacity(on ? (over ? 0.2 : 0.13) : over ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 8)).contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(FoldButton.Press()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).animation(still ? nil : .snappy(duration: 0.24), value: on)
        .help(on ? "시간 줄을 처음부터 끝까지 보기 (⌘0)" : "시간 줄을 늘려 자세히 보기 (⌘+)\n시간 줄 위에서 두 손가락을 벌리거나, ⌘를 누르고 휠을 굴려도 됩니다")
        .accessibilityLabel(on ? "시간 줄 전체 보기" : "시간 줄 늘려 보기")
    }
}

/// 늘린 줄이 양옆으로 이어진다는 것을 흐려지는 끝으로 알린다.
struct StripEdges: ViewModifier {
    let model: MovieModel
    let width: CGFloat
    func body(content: Content) -> some View {
        let on = model.reach.stretched, r = model.ruler(max(MovieModel.grip * 2 + 1, width)), more = on && r.lead + r.per * Double(r.width - r.grip * 2) < model.reel.total - r.per
        content.mask {
            HStack(spacing: 0) {
                fade(on && r.lead > r.per, .leading)
                Rectangle()
                fade(more, .trailing)
            }.padding(.horizontal, on ? 0 : -14).padding(.vertical, -60)
        }
    }
    private func fade(_ on: Bool, _ side: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(on ? 0 : 1), .black], startPoint: side, endPoint: side == .leading ? .trailing : .leading).frame(width: 14)
    }
}
