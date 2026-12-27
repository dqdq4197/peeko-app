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
    private var whole: Double { max(duration, reel.total) }
    private func span(_ width: CGFloat) -> Double { Double(max(1, width - Self.grip * 2)) }
    /// 가장 많이 늘리면 1초가 240pt쯤 된다. 짧은 영상도 여덟 배까지는 늘어난다.
    func furthest(_ width: CGFloat) -> Double { max(8, whole * 240 / span(width)) }
    /// 볼 수 있는 가장 뒤의 시작. 지워서 짧아졌으면 빈 곳까지 밀리지 않는다.
    private func lastLead(_ scale: Double) -> Double { max(0, reel.total - whole / scale) }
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
    /// 재생하는 동안에는 재생선이 4분의 3을 넘지 않게 줄이 흐른다. 다른 곳을 보려고 밀어 두었으면 쫓아가지 않는다.
    func chase(_ old: Double, _ new: Double, _ width: CGFloat) {
        let asked = sought; sought = false
        guard reach.stretched, !tow.held else { return }
        let r = ruler(width), u = reel.joined(new)
        if playing, !seeking {
            // 이미 4분의 3을 넘은 곳에서 재생하면 한 번에 당기지 않고, 흐르면서 조금씩 돌아온다.
            let was = r.x(reel.joined(old)), edge = max(Self.grip + CGFloat(span(width)) * 0.75, was - 2)
            if r.shows(reel.joined(old)), r.x(u) > edge { slide(r.x(u) - edge, width) }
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

/// 시간 줄 맨 아래의 한 줄. 왼쪽은 지금 보이는 곳, 오른쪽은 늘리는 막대다.
struct StripFoot: View {
    let model: MovieModel
    static let height: CGFloat = 40
    var body: some View {
        HStack(spacing: 16) { StripMap(model: model); HStack(spacing: StretchBar.gap) { StretchName(model: model); StretchBar(model: model) } }
            .padding(.horizontal, MovieModel.grip).frame(height: Self.height).disabled(model.progress != nil)
    }
}

/// 시간 줄을 늘리고 줄이는 막대. 왼쪽 끝이 전체 보기다.
struct StretchBar: View {
    let model: MovieModel
    @LocalState private var held = false
    @LocalState private var over = false
    static let track: CGFloat = 104, knob: CGFloat = 15, side: CGFloat = 26, width = track + side * 2, name: CGFloat = 76, gap: CGFloat = 4
    /// 두 배가 될 때마다 같은 폭을 움직인다.
    static func place(_ scale: Double, _ most: Double) -> Double { min(1, max(0, log(max(1, scale)) / log(most))) }
    static func scale(_ v: Double, _ most: Double) -> Double { pow(most, min(1, max(0, v))) }
    var body: some View {
        let w = model.stripWidth, most = model.furthest(w), v = Self.place(model.reach.scale, most), room = Self.track - Self.knob
        HStack(spacing: 0) {
            button("minus", "시간 줄 줄여 보기 (⌘−)", v > 0) { model.stretchLess() }
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 4)
                Capsule().fill(Color.accentColor).frame(width: Self.knob / 2 + room * v, height: 4)
                Circle().fill(.white).overlay(Circle().strokeBorder(.black.opacity(0.14), lineWidth: 0.5)).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: Self.knob, height: Self.knob).scaleEffect(held ? 1.18 : over ? 1.08 : 1).offset(x: room * v)
            }
            .frame(width: Self.track, height: StripFoot.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                held = true
                model.stretch(by: Self.scale((Double(d.location.x) - Double(Self.knob) / 2) / Double(room), most) / model.reach.scale, w)
            }.onEnded { _ in held = false })
            .onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: held).animation(.easeOut(duration: 0.12), value: over)
            .help("시간 줄 늘려 보기 (⌘+ ⌘−, 전체는 ⌘0)\n시간 줄 위에서 ⌘를 누르고 휠을 굴리거나 두 손가락을 벌려도 됩니다")
            button("plus", "시간 줄 늘려 보기 (⌘+)", v < 0.999) { model.stretchMore() }
        }
        .frame(width: Self.width)
        .accessibilityElement(children: .ignore).accessibilityLabel("시간 줄 늘려 보기").accessibilityValue(model.reach.stretched ? ZoomLane.name(model.reach.scale) : "전체")
        .accessibilityAdjustableAction { $0 == .increment ? model.stretchMore() : model.stretchLess() }
    }
    private func button(_ symbol: String, _ help: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.75)).frame(width: Self.side, height: Self.side).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).disabled(!on).help(help)
    }
}

/// 막대가 무엇을 늘리는지 알려 주는 이름. 늘린 뒤에는 한 번에 되돌리는 단추가 된다.
struct StretchName: View {
    let model: MovieModel
    @Still private var still
    var body: some View {
        ZStack(alignment: .trailing) {
            if model.reach.stretched {
                Button { model.stretchNone() } label: { Text("전체 보기").font(.system(size: 12, weight: .medium)).foregroundStyle(.primary.opacity(0.85)).padding(.horizontal, 9).frame(height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0.09, tint: .primary)).help("시간 줄을 처음부터 끝까지 보기 (⌘0)").transition(.opacity)
            } else {
                Text("시간 줄 확대").font(.system(size: 12)).foregroundStyle(.secondary).padding(.trailing, 2).accessibilityHidden(true).transition(.opacity)
            }
        }
        .fixedSize().frame(width: StretchBar.name, alignment: .trailing).animation(still ? nil : .easeOut(duration: 0.14), value: model.reach.stretched)
    }
}

/// 늘렸을 때만 나오는 전체 보기. 밝은 부분이 지금 보이는 곳이고, 끌면 그리로 간다.
struct StripMap: View {
    let model: MovieModel
    @LocalState private var from: Double?
    @LocalState private var over = false
    @Still private var still
    /// 보이는 부분의 자리. 아무리 늘려도 잡을 수 있는 너비를 지킨다.
    static func thumb(_ r: Ruler, total: Double, _ w: CGFloat) -> (x: CGFloat, w: CGFloat) {
        let seen = r.per * Double(r.width - r.grip * 2), part = min(1, seen / max(0.001, total)), own = max(28, w * CGFloat(part)), room = max(0.001, total - seen)
        return ((w - own) * CGFloat(min(1, max(0, r.lead / room))), own)
    }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, r = model.ruler(model.stripWidth), total = model.reel.total, t = Self.thumb(r, total: total, w), on = over || from != nil
            if model.reach.stretched {
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.08)).frame(height: 4)
                    Capsule().fill(.primary.opacity(on ? 0.5 : 0.3)).frame(width: t.w, height: on ? 7 : 5).offset(x: t.x)
                    // 지금 재생 위치. 보이는 곳 밖에 있어도 어느 쪽인지 알 수 있다.
                    Own { Capsule().fill(Color.accentColor).frame(width: 2.5, height: 9).offset(x: CGFloat(model.reel.joined(model.time) / max(0.001, total)) * w - 1.25) }
                }
                .frame(width: w, height: StripFoot.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let room = max(0, total - r.per * Double(r.width - r.grip * 2)), give = Double(max(1, w - t.w))
                    if from == nil {
                        // 밝은 부분 밖을 누르면 그곳을 가운데로 데려온 뒤 이어서 끈다.
                        if v.startLocation.x < t.x || v.startLocation.x > t.x + t.w { model.reach.lead = min(room, max(0, Double(v.startLocation.x - t.w / 2) / give * room)) }
                        from = model.reach.lead
                    }
                    model.reach.lead = min(room, max(0, from! + Double(v.translation.width) / give * room))
                    model.sharpen(model.stripWidth)
                }.onEnded { _ in from = nil })
                .onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: on)
                .transition(.opacity).help("끌어서 옆으로 옮기기").accessibilityLabel("시간 줄에서 보이는 곳")
            }
        }
        .frame(height: StripFoot.height).animation(still ? nil : .easeOut(duration: 0.16), value: model.reach.stretched)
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
