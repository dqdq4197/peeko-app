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
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (span: FaceSpan, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var hover: CGFloat?
    @LocalState private var stuck: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), per = model.duration / span
            let x = { (t: Double) in grip + CGFloat(model.reel.joined(t) / per) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if model.face.spans.isEmpty {
                    HStack(spacing: 4) { Image(systemName: "person.fill").font(.system(size: 10.5, weight: .medium)); Text("여기를 눌러 내 모습 크게 보이기") .font(.system(size: 11)) }.foregroundStyle(.secondary)
                        .frame(width: span, height: Self.height).offset(x: grip).opacity(hover == nil ? 1 : 0)
                }
                if held == nil, let h = hover, let t = time(h, per), let gap = model.spanGap(at: t) {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.face.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .background(Color.face.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.face))
                        .frame(width: CGFloat((gap.upperBound - gap.lowerBound) / per)).offset(x: grip + CGFloat(gap.lowerBound / per)).allowsHitTesting(false).transition(.opacity)
                }
                ForEach(model.face.spans.filter { model.joined($0).length >= 0.3 }) { s in
                    block(s, x(s.end) - x(s.start)).offset(x: x(s.start)).transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { hover = at.x; cursor(part(at.x, x)?.part) } else { hover = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, per, x) }.onEnded { finish($0, per) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.face.spans.map(\.id))
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
            .animation(.easeOut(duration: 0.12), value: hover == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치부터 내 모습 크게 보이기") { model.addSpan(at: model.time) }
    }
    private func time(_ x: CGFloat, _ per: Double) -> Double? {
        let u = Double(x - grip) * per
        if abs(u - model.reel.joined(model.time)) < 7 * per { return model.time }
        return u > model.reel.total + 6 * per ? nil : model.reel.source(max(0, u))
    }
    private func block(_ s: FaceSpan, _ w: CGFloat) -> some View {
        let on = s.id == model.pickedSpan, now = model.time >= s.start && model.time <= s.end
        return RoundedRectangle(cornerRadius: 7).fill(Color.face.opacity(on || now ? 1 : 0.72))
            // 숨는 구간은 빗금으로 비워 보여, 이름을 읽지 않아도 크게와 가려진다.
            .overlay { if s.kind == .hidden { Hatch().stroke(.black.opacity(0.28), lineWidth: 4).clipShape(RoundedRectangle(cornerRadius: 7)) } }
            .overlay {
                HStack(spacing: 0) {
                    edge; Spacer(minLength: 0)
                    if w > 30 { Image(systemName: s.kind.symbol).font(.system(size: 10.5, weight: .semibold)).contentTransition(.symbolEffect(.replace)) }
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
            .accessibilityElement().accessibilityLabel("내 모습 \(s.kind.name)").accessibilityValue(String(format: "%.1f초부터 %.1f초까지", s.start, s.end))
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
    private func change(_ v: DragGesture.Value, _ per: Double, _ x: (Double) -> CGFloat) {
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
        var by = Double(v.translation.width) * per
        // 재생하던 자리, 자른 끝, 이웃한 구간, 줌의 끝에 가까우면 붙는다.
        let j = model.joined(d.span), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        var marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end]
        for s in model.joinedSpans where s.id != d.span.id { marks += [s.start, s.end] }
        for z in model.joinedZooms { marks += [z.start, z.end] }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if stuck != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        stuck = best?.mark
        model.drag(d.span, d.part, by: by)
        if let s = model.pickedPart, d.part != .whole { model.seek(d.part == .start ? s.start : s.end) }
    }
    private func finish(_ v: DragGesture.Value, _ per: Double) {
        if let d = held {
            if moved { model.endEdit() }
            model.pickSpan(d.span.id)
        } else if abs(v.translation.width) < 4 {
            if let t = time(v.startLocation.x, per), model.spanGap(at: t) != nil { model.addSpan(at: t) } else { model.pickedSpan = nil }
        }
        held = nil; moved = false; stuck = nil; model.anchor = nil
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

/// 고른 구간을 크게와 숨기기 사이에서 바꾸고 지운다.
struct FaceControls: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 2) {
            if let s = model.pickedPart, model.showsSpans {
                Text("내 모습 \(MovieModel.seconds(model.joined(s).length))").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize().padding(.trailing, 5)
                ForEach(FaceSpan.Kind.allCases, id: \.self) { k in
                    let on = s.kind == k
                    Button { model.setSpan(k) } label: {
                        Text(k.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(on ? Color.white : .primary.opacity(0.75)).frame(width: 52, height: 24)
                            .background(Color.face.opacity(on ? 1 : 0), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(k == .big ? "이 구간에서 내 모습으로 화면을 채웁니다" : "이 구간에서 내 모습을 감춥니다").accessibilityAddTraits(on ? .isSelected : [])
                }
                Button { model.removeSpan() } label: { Image(systemName: "trash").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("구간 지우기 (Delete)").accessibilityLabel("구간 지우기")
                Divider().frame(height: 16).padding(.horizontal, 6)
            }
        }
        .transition(.opacity).disabled(model.progress != nil).animation(still ? nil : .snappy(duration: 0.2), value: model.pickedSpan)
        .background {
            if model.pickedPart != nil, model.progress == nil {
                Group {
                    Button("") { model.removeSpan() }.keyboardShortcut(.delete, modifiers: [])
                    Button("") { model.pickedSpan = nil }.keyboardShortcut(.escape, modifiers: [])
                }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}
