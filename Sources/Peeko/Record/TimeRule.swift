import AVFoundation
import AppKit
import SwiftUI

/// 눈금의 간격. 숫자가 겹치지 않는 가장 촘촘한 것을 쓴다.
@MainActor
enum Ticks {
    /// 숫자 사이의 때와, 그 사이를 나누는 작은 금의 수.
    static let steps: [(big: Double, parts: Int)] = [(0.1, 1), (0.2, 2), (0.5, 5), (1, 5), (2, 4), (5, 5), (10, 5), (15, 3), (30, 6), (60, 6), (120, 4), (300, 5), (600, 5), (900, 3), (1800, 6), (3600, 6)]
    static let room: CGFloat = 76
    static func step(_ per: Double) -> (big: Double, parts: Int) { steps.first { CGFloat($0.big / per) >= room } ?? steps.last! }
    static func name(_ t: Double, _ big: Double) -> String { MovieModel.clock(t, fine: big < 1) }
    /// 보이는 곳에 들어오는 큰 금의 차례. 때는 남길 구간의 처음부터 잰다.
    static func seen(_ r: Ruler, _ a: Double, _ b: Double, _ step: Double) -> ClosedRange<Int>? {
        let lo = Int((max(0, r.u(-60) - a) / step).rounded(.up)), hi = Int(((min(b, r.u(r.width)) - a) / step + 1e-6).rounded(.down))
        return lo <= hi ? lo...hi : nil
    }
}

extension LaneKind {
    var tint: Color { switch self { case .face: .face; case .zoom: .zoom; case .note, .caption: .note; case .sign: .sign; case .say: .say; case .music: .musicBlock; case .effect: .effect } }
}

extension MovieModel {
    /// 끌고 있는 칸의 줄과, 착 붙은 때(이은 때).
    struct Grasp: Equatable { var lane: LaneKind, mark: Double? }
    /// 가리킨 곳의 장면. 때는 원본의 때다.
    struct Peek { var at: Double, image: CGImage }

    func clutch(_ l: LaneKind, _ mark: Double?) { let g = Grasp(lane: l, mark: mark); if grasp != g { grasp = g } }

    /// 고른 칸이 차지하는 때(이은 때).
    var pickedReach: (lane: LaneKind, a: Double, b: Double)? {
        if let z = pickedZoom { let j = reel.joined(z); return (.zoom, j.start, j.end) }
        if let n = pickedWords { let j = joined(n); return (.note, j.start, j.end) }
        if let s = pickedMark { let j = joined(s); return (.sign, j.start, j.end) }
        if let s = pickedPart { let j = joined(s); return (.face, j.start, j.end) }
        if let id = pickedSay, let p = spoken.first(where: { $0.say.id == id }) { return (.say, p.at, p.at + p.length) }
        if let id = pickedEffect, let e = effects.first(where: { $0.id == id }), let p = place(e) { return (.effect, p.at, p.at + p.length) }
        if let tune, tune.id == pickedTune, let song { let p = tune.span(trim.length, song.seconds); return (.music, trim.start + p.from, trim.start + p.to) }
        return nil
    }

    /// 마우스가 가리킨 때(이은 때). 재생하거나 무언가를 끄는 동안과, 남길 구간 밖에서는 없다.
    func pointed(_ width: CGFloat) -> (u: Double, film: Bool)? {
        guard let point, !playing, grasp == nil, take == nil, progress == nil, gate == nil, carry == nil else { return nil }
        let r = ruler(width), t = trim, u = r.u(point.x), slack = 2 * r.per
        guard u > t.start - slack, u < t.end + slack else { return nil }
        return (min(t.end, max(t.start, u)), point.y < TimeRule.film)
    }
    /// 시간 줄 위에서 마우스가 옮겨졌다. 필름 위에 잠깐 머물러야 장면이 나온다. 지나갈 때마다 번쩍이면 어지럽다.
    func aim(_ p: CGPoint?) {
        guard point != p else { return }
        point = p
        guard let at = pointed(stripWidth), at.film else { dwell?.cancel(); dwell = nil; if peeking { peeking = false }; return }
        if peeking { glimpse(reel.source(at.u)); return }
        guard dwell == nil else { return }
        dwell = Task { [weak self] in
            try? await Moment.wait(0.16)
            guard !Task.isCancelled, let self else { return }
            dwell = nil
            guard !closed, let at = pointed(stripWidth), at.film else { return }
            glimpse(reel.source(at.u)); peeking = true
        }
    }
    /// 그 장면을 읽는다. 읽는 동안 또 옮기면 마지막 자리만 읽는다.
    private func glimpse(_ t: Double) {
        sighted = t
        guard glimpsing == nil else { return }
        glimpsing = Task { [weak self] in
            var open: [URL: AVAssetImageGenerator] = [:]
            while let self, !self.closed, let t = self.sighted {
                self.sighted = nil
                let p = self.place(of: t), near = CMTime(seconds: 0.04, preferredTimescale: 600)
                let g = open[p.piece.url] ?? AVAssetImageGenerator(asset: p.piece.asset)
                if open[p.piece.url] == nil { g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 420, height: 420); g.requestedTimeToleranceBefore = near; g.requestedTimeToleranceAfter = near; open[p.piece.url] = g }
                let stock = self.stock, image = try? await g.image(at: CMTime(seconds: p.time, preferredTimescale: 600)).image
                if let image, self.stock == stock, let c = self.dressed(image, stock.index(at: t)) { self.peek = Peek(at: t, image: c) }
            }
            self?.glimpsing = nil
        }
    }
    /// 지금 보여 줄 그림. 아직 읽지 못했으면 필름의 그림을 대신 쓴다.
    func scene(_ t: Double, _ per: Double) -> CGImage? {
        if let peek, abs(peek.at - t) < max(0.35, 10 * per) { return peek.image }
        return thumb(at: t, of: cells)
    }
    /// 이음매와 클릭한 때 가운데 가까운 것.
    func seam(_ u: Double, _ near: Double) -> Double? {
        let marks = reel.clips.dropFirst().map { reel.joined($0.start) } + clicks.filter { !reel.isCut($0.t) }.map { reel.joined($0.t) }
        return marks.min { abs($0 - u) < abs($1 - u) }.flatMap { abs($0 - u) < near ? $0 : nil }
    }
}

/// 필름과 줄들 사이의 시간 눈금. 누르거나 끌면 재생선이 따라온다. 줄의 빈 곳과 달리 아무것도 새로 생기지 않는다.
struct TimeRule: View {
    /// 필름의 높이, 눈금의 높이, 눈금이 들어가 줄들이 내려간 높이.
    static let film: CGFloat = 48, height: CGFloat = 18, tuck: CGFloat = 5, room = height + 8 - tuck * 2
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var over = false
    @LocalState private var held = false
    @LocalState private var stuck: Double?
    @Still private var still
    var body: some View {
        GeometryReader { g in
            let r = model.ruler(g.size.width), t = model.trim
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(held ? 0.16 : over ? 0.1 : 0)).padding(.horizontal, grip - 4)
                TickMarks(ruler: r, from: t.start, to: t.end).equatable()
                Own { TickNames(ruler: r, from: t.start, to: t.end, hidden: hidden(r, t.start, t.end)).equatable() }
                Own { band(r) }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case .active = p { over = true; if !held { NSCursor.openHand.set() } } else { over = false; if !held { NSCursor.arrow.set() } }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { scrub($0, g.size.width) }.onEnded { _ in model.letGo(); held = false; stuck = nil; NSCursor.arrow.set() })
            // 끼워 넣을 자리가 벌어지면 뒤의 때가 어긋난다. 그동안에는 비워 둔다.
            .opacity(model.gate == nil ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: over).animation(.easeOut(duration: 0.12), value: held).animation(.easeOut(duration: 0.12), value: model.gate == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .help("누르거나 끌면 재생 위치가 옮겨집니다")
        .accessibilityElement(children: .ignore).accessibilityLabel("시간 눈금").accessibilityValue(MovieModel.clock(model.spot, fine: true))
        .accessibilityAdjustableAction { model.leap($0 == .increment ? 1 : -1) }
    }
    private func scrub(_ v: DragGesture.Value, _ width: CGFloat) {
        if !held { held = true; model.stopPlaying(); NSCursor.closedHand.set() }
        let r = model.ruler(width), t = model.trim, u = min(t.end, max(t.start, r.u(v.location.x))), hit = abs(v.translation.width) > 3 ? model.seam(u, 4 * r.per) : nil
        if let hit, hit != stuck { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        stuck = hit; model.seek(model.reel.source(hit ?? u))
        model.pull(v.location.x, moved: v.translation.width, width) { scrub(v, width) }
    }

    /// 눈금 위에 뜨는 알약: 끄는 칸의 처음, 끝, 길이이거나 가리킨 때.
    static func label(_ model: MovieModel, _ r: Ruler) -> (text: String, x: CGFloat, w: CGFloat, tint: Color?)? {
        let zero = model.trim.start
        if model.grasp != nil, let p = model.pickedReach {
            let from = MovieModel.clock(p.a - zero, fine: true), short = p.lane == .effect
            let w: CGFloat = short ? 58 : 148, middle = short ? r.x(p.a) : (max(0, r.x(p.a)) + min(r.width, r.x(p.b))) / 2
            return (short ? from : "\(from) – \(MovieModel.clock(p.b - zero, fine: true)) · \(MovieModel.seconds(p.b - p.a))", min(r.width - w, max(0, middle - w / 2)), w, p.lane.tint)
        }
        guard let p = model.pointed(r.width), !p.film else { return nil }
        return (MovieModel.clock(p.u - zero, fine: true), min(r.width - 54, max(0, r.x(p.u) - 27)), 54, nil)
    }
    /// 알약에 걸리는 숫자는 잠시 숨긴다. 잘린 숫자가 옆에 남으면 지저분하다.
    private func hidden(_ r: Ruler, _ a: Double, _ b: Double) -> [Int] {
        guard let l = Self.label(model, r) else { return [] }
        let step = Ticks.step(r.per).big
        return Ticks.seen(r, a, b, step)?.filter { let x = r.x(a + Double($0) * step); return x < l.x + l.w + 4 && x + 40 > l.x } ?? []
    }
    @ViewBuilder private func band(_ r: Ruler) -> some View {
        if model.grasp == nil, let p = model.pickedReach, let c = r.cut(r.x(p.a), r.x(p.b)) {
            Capsule().fill(p.lane.tint).frame(width: max(4, c.w), height: 3).offset(x: c.x).allowsHitTesting(false).transition(.opacity)
        }
    }
    /// 선보다 위에 그려, 가리킨 선이 숫자를 가로지르지 않게 한다.
    @ViewBuilder static func tag(_ model: MovieModel, _ r: Ruler) -> some View {
        if let l = label(model, r) {
            Text(l.text).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(l.tint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white)).fixedSize()
                .frame(width: l.w, height: height)
                .background { Capsule().fill(l.tint ?? Color(nsColor: .windowBackgroundColor)).overlay { Capsule().strokeBorder(.primary.opacity(l.tint == nil ? 0.45 : 0), lineWidth: 1) } }
                .offset(x: l.x, y: film + 8 - tuck).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// 크고 작은 금. 늘리거나 밀 때만 다시 그린다.
private struct TickMarks: View, Equatable {
    let ruler: Ruler, from: Double, to: Double
    var body: some View {
        Canvas { g, _ in
            let s = Ticks.step(ruler.per), small = s.big / Double(s.parts)
            guard let all = Ticks.seen(ruler, from, to, small) else { return }
            var big = Path(), little = Path()
            for i in all { let x = ruler.x(from + Double(i) * small).rounded() - 0.5; if i % s.parts == 0 { big.addRect(CGRect(x: x, y: 1, width: 1, height: 7)) } else { little.addRect(CGRect(x: x, y: 1, width: 1, height: 4)) } }
            g.fill(big, with: .color(.primary.opacity(0.4))); g.fill(little, with: .color(.primary.opacity(0.2)))
        }.allowsHitTesting(false)
    }
}
private struct TickNames: View, Equatable {
    let ruler: Ruler, from: Double, to: Double, hidden: [Int]
    var body: some View {
        Canvas { g, _ in
            let step = Ticks.step(ruler.per).big
            guard let all = Ticks.seen(ruler, from, to, step) else { return }
            for i in all where !hidden.contains(i) {
                let t = g.resolve(Text(Ticks.name(Double(i) * step, step)).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.primary.opacity(0.62))), x = ruler.x(from + Double(i) * step) + 4
                // 끝에 걸려 잘리는 숫자는 적지 않는다.
                if x + t.measure(in: CGSize(width: 80, height: 20)).width <= ruler.width { g.draw(t, at: CGPoint(x: x, y: 11), anchor: .leading) }
            }
        }.allowsHitTesting(false)
    }
}

/// 큰 금에서 맨 아래 줄까지 내려오는 옅은 선. 줄들 뒤에 있어 칸을 가리지 않는다.
struct LaneGrid: View {
    let model: MovieModel
    var body: some View {
        GeometryReader { g in let t = model.trim; Lines(ruler: model.ruler(g.size.width), from: t.start, to: t.end).equatable().opacity(model.gate == nil ? 1 : 0) }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private struct Lines: View, Equatable {
        let ruler: Ruler, from: Double, to: Double
        var body: some View {
            Canvas { g, size in
                let step = Ticks.step(ruler.per).big
                guard let all = Ticks.seen(ruler, from, to, step) else { return }
                g.fill(Path { p in for i in all { p.addRect(CGRect(x: ruler.x(from + Double(i) * step).rounded() - 0.5, y: 0, width: 1, height: size.height)) } }, with: .color(.primary.opacity(0.1)))
            }
        }
    }
}

/// 필름부터 맨 아래 줄까지 이어지는 선: 가리킨 때, 끄는 칸의 양 끝, 착 붙은 때.
struct TimeGuides: View {
    let model: MovieModel
    var body: some View {
        GeometryReader { g in
            Own {
                let r = model.ruler(g.size.width), h = g.size.height
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if let q = model.grasp, let p = model.pickedReach {
                        ForEach(p.lane == .effect ? [p.a] : [p.a, p.b], id: \.self) { u in line(p.lane.tint, 1.5, TimeRule.film + 3, r.x(u), -2) }
                        if let m = q.mark { line(.clip, 2, h + 2, r.x(m), -2) }
                    } else if let p = model.pointed(g.size.width) {
                        line(Color(nsColor: .secondaryLabelColor), 1, h, r.x(p.u), 0).background(alignment: .topLeading) { line(Color(nsColor: .windowBackgroundColor).opacity(0.6), 3, h, r.x(p.u), 0) }
                    }
                    TimeRule.tag(model, r)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func line(_ c: Color, _ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) -> some View { Rectangle().fill(c).frame(width: w, height: h).offset(x: x - w / 2, y: y) }
}

/// 필름에서 가리킨 때의 장면. 큰 화면과 재생선은 보던 자리에 그대로 둔다.
struct PeekCard: View {
    let model: MovieModel, width: CGFloat
    @Still private var still
    static func size(_ image: CGImage) -> CGSize {
        let k = CGFloat(image.width) / CGFloat(max(1, image.height)), h = min(100, 190 / k)
        return CGSize(width: h * k, height: h)
    }
    var body: some View {
        Own {
            let r = model.ruler(max(MovieModel.grip * 2 + 1, width)), p = model.peeking ? model.pointed(width) : nil
            ZStack(alignment: .topLeading) {
                Color.clear
                if let p, p.film, let image = model.scene(model.reel.source(p.u), r.per) {
                    let s = Self.size(image), box = max(66, s.width) + 8, tall = s.height + 27
                    VStack(spacing: 3) {
                        Image(decorative: image, scale: 1).resizable().frame(width: s.width, height: s.height).clipShape(RoundedRectangle(cornerRadius: 5))
                        Text(MovieModel.clock(p.u - model.trim.start, fine: true)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.primary).frame(height: 15)
                    }
                    .padding(.top, 4).padding(.bottom, 5).frame(width: box, height: tall)
                    .background { RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.14), lineWidth: 1) }.shadow(color: .black.opacity(0.3), radius: 9, y: 4) }
                    .offset(x: min(width - box, max(0, r.x(p.u) - box / 2)), y: -tall - 6)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: p?.film == true)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 필름과 줄 위의 마우스를 안다. 안쪽의 줄이 저마다 마우스를 받아도 자리는 여기서 한 번에 정한다. 누르는 동안에는 없는 것으로 친다.
struct Aim: NSViewRepresentable {
    let model: MovieModel
    func makeNSView(context: Context) -> Pad { let v = Pad(); v.model = model; return v }
    func updateNSView(_ v: Pad, context: Context) { v.model = model }

    @MainActor
    final class Pad: NSView {
        weak var model: MovieModel?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] e in
                MainActor.assumeIsolated { self?.press(e) }; return e
            }
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard trackingAreas.isEmpty else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { tell(e.locationInWindow) }
        override func mouseMoved(with e: NSEvent) { tell(e.locationInWindow) }
        override func mouseExited(with e: NSEvent) { model?.aim(nil) }
        private func press(_ e: NSEvent) {
            guard e.window === window else { return }
            if e.type == .leftMouseUp { tell(e.locationInWindow, up: true) } else { model?.aim(nil) }
        }
        func tell(_ at: NSPoint, up: Bool = false) {
            guard up || NSEvent.pressedMouseButtons == 0 else { return }
            let p = convert(at, from: nil)
            model?.aim(bounds.contains(p) ? p : nil)
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
