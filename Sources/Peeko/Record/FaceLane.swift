import AppKit
import SwiftUI

extension Color { static let face = Color(red: 0.78, green: 0.36, blue: 0.06) }

extension MovieModel {
    /// 구간이 있거나 '내 모습'을 고치는 동안에만 줄을 보인다.
    var showsSpans: Bool { raw?.face != nil && face.look.shown && (side == .face || !face.spans.isEmpty) }
}

/// 내 모습을 크게 보이거나 숨기는 구간의 줄. 끌어 옮기고, 끝을 당겨 길이를 바꾸고, 빈 곳을 누르면 새로 놓는다.
struct FaceLane: View {
    static let height: CGFloat = 26
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (span: FaceSpan, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var hover: CGFloat?
    @LocalState private var stuck: Double?
    @Still private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), per = ruler.per
            let x = { (t: Double) in ruler.x(model.reel.joined(t)) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if model.face.spans.isEmpty {
                    HStack(spacing: 4) { Image(systemName: "person.fill").font(.system(size: 10.5, weight: .medium)); Text("여기를 눌러 내 모습 크게 보이기") .font(.system(size: 11)) }.foregroundStyle(.secondary)
                        .frame(width: span, height: Self.height).offset(x: grip).opacity(hover == nil ? 1 : 0)
                }
                // 재생하는 동안 포인터가 줄 위에 있어도 여기만 다시 그린다.
                Own {
                    if held == nil, let h = hover, let t = time(h, ruler), let gap = model.spanGap(at: t) {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.face.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .background(Color.face.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.face))
                            .frame(width: CGFloat((gap.upperBound - gap.lowerBound) / per)).offset(x: ruler.x(gap.lowerBound)).allowsHitTesting(false).transition(.opacity)
                    }
                }
                let all = Crowd.split(model.face.spans.compactMap { s in model.joined(s).length < 0.3 ? nil : { ruler.cut(x($0.0), x($0.1)) }(model.held(s.start, s.end)).map { Crowd.Seat(item: s, x: $0.x, w: $0.w) } }) { $0.id == model.pickedSpan || $0.id == held?.span.id }
                CrowdBars(all: all.bars, color: .face, name: L("내 모습 구간"))
                ForEach(all.seats) { s in Own { block(s.item, s.w) }.offset(x: s.x).rides(model, { model.reel.joined(($0.0 + $0.1) / 2) }(model.held(s.item.start, s.item.end)), per).transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity)) }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { hover = at.x; cursor(part(at.x, x)?.part) } else { hover = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { finish($0, ruler) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.face.spans.map(\.id))
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
            .animation(.easeOut(duration: 0.12), value: hover == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치부터 내 모습 크게 보이기") { model.addSpan(at: model.time) }
    }
    private func time(_ x: CGFloat, _ ruler: Ruler) -> Double? {
        let u = ruler.u(x), per = ruler.per
        if abs(u - model.reel.joined(model.time)) < 7 * per { return model.time }
        return u > model.reel.total + 6 * per ? nil : model.reel.source(max(0, u))
    }
    private func block(_ s: FaceSpan, _ w: CGFloat) -> some View {
        let on = s.id == model.pickedSpan, now = model.litSpan == s.id
        return RoundedRectangle(cornerRadius: 7).fill(Color.face.opacity(on || now ? 1 : 0.72))
            // 숨는 구간은 빗금으로 비워 보여, 이름을 읽지 않아도 크게와 가려진다.
            .overlay { if s.kind == .hidden { Hatch().stroke(.black.opacity(0.28), lineWidth: 4).clipShape(RoundedRectangle(cornerRadius: 7)) } }
            .overlay {
                HStack(spacing: 0) {
                    edge; Spacer(minLength: 0)
                    if w > 30 { SwapIcon(name: s.kind.symbol).font(.system(size: 10.5, weight: .semibold)) }
                    if w > 58 { Text(s.kind.name).font(.system(size: 11, weight: .semibold)).fixedSize().padding(.leading, 4) }
                    Spacer(minLength: 0); edge
                }.foregroundStyle(.white).padding(.horizontal, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2))
            .frame(width: max(8, w), height: Self.height)
            .animation(.easeOut(duration: 0.15), value: on || now).animation(still ? nil : .snappy(duration: 0.18), value: s.kind)
            .contextMenu {
                ForEach(FaceSpan.Kind.allCases, id: \.self) { k in Button(k.title) { model.pickSpan(s.id); model.setSpan(k) } }
                Divider()
                Button("구간 지우기", role: .destructive) { model.pickedSpan = s.id; model.removeSpan() }
            }
            .accessibilityElement().accessibilityLabel("내 모습 \(s.kind.name)").accessibilityValue(String(format: L("%.1f초부터 %.1f초까지"), s.start, s.end))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickSpan(s.id) }
            .accessibilityAction(named: "지우기") { model.pickedSpan = s.id; model.removeSpan() }
    }
    private var edge: some View { Capsule().fill(.white.opacity(0.6)).frame(width: 2, height: 11) }

    private func part(_ p: CGFloat, _ x: (Double) -> CGFloat) -> (span: FaceSpan, part: MovieModel.Part)? {
        for s in model.face.spans where model.joined(s).length >= 0.3 {
            let a = x(s.start), b = x(s.end), e = min(9, (b - a) / 4)
            if p >= a - 3, p <= b + 3 { return (s, p < a + e ? .start : p > b - e ? .end : .whole) }
        }
        return nil
    }
    private func cursor(_ p: MovieModel.Part?) {
        guard held == nil else { return }
        switch p { case .start, .end: NSCursor.resizeLeftRight.set(); case .whole: NSCursor.openHand.set(); case nil: NSCursor.pointingHand.set() }
    }
    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per, x = { (t: Double) in ruler.x(model.reel.joined(t)) }
        if held == nil, !moved {
            guard let hit = part(v.startLocation.x, x) else { return }
            held = hit
            if model.pickedSpan != hit.span.id { model.pickedSpan = hit.span.id }
        }
        guard let d = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit(); model.anchor = model.time
            if d.part == .whole { NSCursor.closedHand.set() }
        }
        defer { model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) } }
        var by = Double(v.translation.width + model.tow.slid) * per
        // 재생하던 자리, 자른 끝, 이웃한 구간, 줌의 끝에 가까우면 붙는다.
        let j = model.joined(d.span), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        var marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end]
        for s in model.joinedSpans where s.id != d.span.id { marks += [s.start, s.end] }
        for z in model.joinedZooms { marks += [z.start, z.end] }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if stuck != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        stuck = best?.mark; model.clutch(.face, best?.mark)
        model.drag(d.span, d.part, by: by)
        if let s = model.pickedPart, d.part != .whole { model.seek(d.part == .start ? s.start : s.end) }
    }
    private func finish(_ v: DragGesture.Value, _ ruler: Ruler) {
        model.letGo()
        if let d = held {
            if moved { model.endEdit() }
            model.pickSpan(d.span.id)
        } else if abs(v.translation.width) < 4 {
            if let t = time(v.startLocation.x, ruler), model.spanGap(at: t) != nil { model.addSpan(at: t) } else { model.pickedSpan = nil }
        }
        held = nil; moved = false; stuck = nil; model.anchor = nil
        if model.pickedPart != nil { model.follow(.face) }
    }
}

/// 비스듬한 줄무늬.
private struct Hatch: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for x in stride(from: r.minX - r.height, to: r.maxX, by: 10) { p.move(to: CGPoint(x: x, y: r.maxY)); p.addLine(to: CGPoint(x: x + r.height, y: r.minY)) }
        return p
    }
}

