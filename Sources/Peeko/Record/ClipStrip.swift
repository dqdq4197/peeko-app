import AppKit
import SwiftUI

extension Color { static let clip = Color(red: 1, green: 0.79, blue: 0.2) }

/// 조각을 나누고 지우고 빨리 감는 일.
extension MovieModel {
    var canSplit: Bool { progress == nil && reel.canSplit(time) }
    func split() { guard canSplit else { return }; stopPlaying(); edit { reel.split(time) }; if !Self.knowsSplit { Self.knowsSplit = true } }
    /// 한 번 나눠 보았으면 가위에 이름을 붙이지 않는다.
    static var knowsSplit = false
    func pickClip(_ id: UUID?) { pickedClip = id }
    var canRemoveClip: Bool { progress == nil && reel.clips.count > 1 }
    func removeClip(_ id: UUID) { if canRemoveClip { stopPlaying(); edit { reel.remove(id) } } }
    func restore(after i: Int) { guard progress == nil else { return }; stopPlaying(); edit { reel.restore(after: i) } }
    func setRate(_ id: UUID, _ r: Double) { guard progress == nil else { return }; stopPlaying(); edit { reel.setRate(id, r) } }
    func joinClip(_ i: Int) { edit { reel.join(i) } }
    static func seconds(_ s: Double) -> String { s < 60 ? String(format: "%.1f초", s) : String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// 썸네일 띠. 양 끝을 당겨 자르고, 재생 위치에서 나누고, 조각을 골라 지우거나 빨리 감는다.
struct MovieTimeline: View {
    @ObservedObject var model: MovieModel
    @LocalState private var target: Target?
    @LocalState private var over: Int?
    @LocalState private var pointed: UUID?
    @LocalState private var snapped: Double?
    @Environment(\.accessibilityReduceMotion) private var still
    private enum Target { case start, end, head }
    static let grip: CGFloat = 12
    private var grip: CGFloat { Self.grip }

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), h = g.size.height, per = model.duration / span, reel = model.reel
            let x = { (t: Double) in grip + CGFloat(reel.joined(t) / per) }
            let a = x(reel.clips[0].start), b = x(reel.clips.last!.end), stop = grip + CGFloat(reel.total / per)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span, height: h).offset(x: grip)
                ForEach(Array(reel.runs.enumerated()), id: \.element.id) { i, run in
                    piece(i, run, reel.clips[i], span, h, per).offset(x: x(run.start) + (i > 0 ? 1.5 : 0))
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
                Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, a - grip), height: h).offset(x: grip).allowsHitTesting(false)
                Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, stop - b), height: h).offset(x: b).allowsHitTesting(false)
                handle("chevron.compact.left", h, reel.clips[0]).offset(x: a - grip)
                handle("chevron.compact.right", h, reel.clips.last!).offset(x: b)
                if model.zoomOn {
                    ForEach(model.clicks.indices, id: \.self) { i in
                        if !reel.isCut(model.clicks[i].t) {
                            Circle().fill(Color(red: 0.98, green: 0.76, blue: 0.18)).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).shadow(color: .black.opacity(0.35), radius: 1.5)
                                .frame(width: 9, height: 9).offset(x: x(model.clicks[i].t) - 4.5, y: h / 2 - 4.5)
                        }
                    }.transition(.opacity).allowsHitTesting(false)
                }
                CalmMarks(model: model, x: x, height: h)
                Capsule().fill(.white).frame(width: 3, height: h + 6).shadow(radius: 2).offset(x: x(model.time) - 1.5, y: -3).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                var u = Double(v.location.x - grip) * per
                if target == nil {
                    let s = v.startLocation.x
                    target = s < a + 3 && s > a - grip - 6 ? .start : s > b - 3 && s < b + grip + 6 ? .end : .head
                    if target == .head { model.stopPlaying() } else { model.beginEdit(); NSCursor.resizeLeftRight.set() }
                }
                // 이음매와 클릭한 때 가까이에서는 착 붙는다. 양 끝을 당길 때는 재생하던 위치에도 붙는다.
                if abs(v.translation.width) > 3 {
                    let marks = reel.clips.dropFirst().map { reel.joined($0.start) } + model.clicks.filter { !reel.isCut($0.t) }.map { reel.joined($0.t) }
                    let hit = marks.min { abs($0 - u) < abs($1 - u) }.flatMap { abs($0 - u) < 4 * per ? $0 : nil }
                    if let hit { u = hit; if snapped != hit { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
                    snapped = hit
                }
                let t = reel.source(max(0, u), before: target == .end)
                switch target! {
                case .start: model.setStart(t)
                case .end: model.setEnd(t)
                case .head: model.seek(t)
                }
            }.onEnded { v in
                if target == .head, abs(v.translation.width) < 4, reel.clips.count > 1 {
                    // 조각이 하나뿐일 때는 위치만 옮긴다.
                    let t = reel.source(Double((v.startLocation.x - grip)) * per)
                    model.pickClip(reel.index(at: t).map { reel.clips[$0].id })
                } else { model.endEdit() }
                target = nil; snapped = nil; NSCursor.arrow.set()
            })
            .onContinuousHover { p in
                guard target == nil else { return }
                guard case let .active(at) = p else { pointed = nil; NSCursor.arrow.set(); return }
                let edge = (at.x > a - grip - 6 && at.x < a + 3) || (at.x > b - 3 && at.x < b + grip + 6)
                (edge ? NSCursor.resizeLeftRight : .pointingHand).set()
                pointed = edge || reel.clips.count < 2 || at.x > stop ? nil : reel.index(at: reel.source(Double(at.x - grip) * per)).map { reel.clips[$0].id }
            }
            .overlay(alignment: .topLeading) { seams(x) }
            .overlay(alignment: .topLeading) { bubble(min(g.size.width - 44, max(44, x(model.time)))) }
            .overlay(alignment: .topLeading) { scissors.frame(width: 90, height: 26).offset(x: x(model.time) - 45, y: -30) }
            .animation(still ? nil : .snappy(duration: 0.28), value: reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
        }
        .disabled(model.progress != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("남길 구간")
        .accessibilityValue(String(format: "%.1f초부터 %.1f초까지, 조각 %d개", model.trim.start, model.trim.end, model.reel.clips.count))
    }

    /// 조각 하나. run은 앞뒤로 잘라 낸 곳까지, kept는 남긴 곳이다.
    private func piece(_ i: Int, _ run: Clip, _ kept: Clip, _ span: CGFloat, _ h: CGFloat, _ per: Double) -> some View {
        let first = i == 0, last = i == model.reel.clips.count - 1, w = max(1, CGFloat(run.length / per) - (first ? 0 : 1.5) - (last ? 0 : 1.5))
        let on = kept.id == model.pickedClip, tint = on ? Color.clip : .accentColor
        let from = CGFloat((kept.start - run.start) / run.rate / per) - (first ? grip : 0), to = w - CGFloat((run.end - kept.end) / run.rate / per) + (last ? grip : 0)
        return ZStack(alignment: .topLeading) {
            tiles(run, span, h, per).frame(width: w, height: h, alignment: .topLeading).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: model.reel.clips.count > 1 ? 6 : 0))
            Rectangle().fill(.white.opacity(pointed == kept.id && !on ? 0.16 : 0)).frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
            RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 3).frame(width: max(4, to - from), height: h).offset(x: from)
            // 짧은 조각에는 그림만 둔다.
            if kept.rate != 1, to - from > 26 {
                HStack(spacing: 3) { Image(systemName: "forward.fill").font(.system(size: 8.5)); if to - from > 50 { Text(ZoomLane.name(kept.rate)) } }.font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, to - from > 50 ? 6 : 4).frame(height: 18).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).offset(x: from + (first ? grip : 0) + (to - from > 50 ? 6 : 4), y: h - 24).transition(.opacity)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading).contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: pointed)
        .contextMenu { menu(i, kept) }
        .accessibilityElement().accessibilityLabel("조각 \(i + 1)\(kept.rate == 1 ? "" : ", \(ZoomLane.name(kept.rate)) 빠르게")").accessibilityValue(MovieModel.seconds(kept.length))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.pickClip(kept.id); model.seek(kept.start) }
        .accessibilityAction(named: "지우기") { model.removeClip(kept.id) }
    }
    /// 썸네일은 원본의 때에 맞춰 놓는다. 나누어도 그림이 움직이지 않고, 빨리 감아도 찌그러지지 않는다.
    private func tiles(_ run: Clip, _ span: CGFloat, _ h: CGFloat, _ per: Double) -> some View {
        let n = 12, step = model.duration / Double(n) * run.rate, k0 = Int((run.start / step).rounded(.down)), k1 = max(k0 + 1, Int((run.end / step - 1e-6).rounded(.up)))
        return ZStack(alignment: .topLeading) {
            ForEach(k0..<k1, id: \.self) { k in
                let middle = min(run.end, max(run.start, (Double(k) + 0.5) * step)), at = min(n - 1, Int(middle / model.duration * Double(n)))
                if at < model.thumbs.count {
                    Image(decorative: model.thumbs[at], scale: 1).resizable().scaledToFill().frame(width: span / CGFloat(n), height: h).clipped()
                        .offset(x: CGFloat((Double(k) * step - run.start) / run.rate / per))
                }
            }
        }
    }
    @ViewBuilder private func menu(_ i: Int, _ c: Clip) -> some View {
        Button("재생 위치에서 나누기") { model.split() }.keyboardShortcut("s", modifiers: []).disabled(!model.canSplit)
        Button("재생 위치 앞을 모두 버리기") { model.setStart(model.time) }.keyboardShortcut("[", modifiers: [])
        Button("재생 위치 뒤를 모두 버리기") { model.setEnd(model.time) }.keyboardShortcut("]", modifiers: [])
        Divider()
        Menu("빠르기") {
            ForEach([1, 1.5, 2, 3, 4], id: \.self) { r in Toggle(ZoomLane.name(r), isOn: Binding(get: { c.rate == r }, set: { _ in model.setRate(c.id, r) })) }
        }
        if model.reel.canJoin(i) { Button("뒤 조각과 붙이기") { model.joinClip(i) } }
        if model.reel.canJoin(i - 1) { Button("앞 조각과 붙이기") { model.joinClip(i - 1) } }
        Divider()
        Button("조각 지우기", role: .destructive) { model.removeClip(c.id) }.disabled(!model.canRemoveClip)
    }
    /// 지운 곳의 이음매. 누르면 되살린다.
    private func seams(_ x: @escaping (Double) -> CGFloat) -> some View {
        let clips = model.reel.clips, cuts = clips.indices.filter { model.reel.cut(after: $0) > 0.02 }, places = cuts.map { x(clips[$0 + 1].start) }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(cuts.enumerated()), id: \.element) { n, i in
                // 이음매가 가까이 붙어 있으면 길이는 빼고 작게 둔다.
                let tight = (n > 0 && places[n] - places[n - 1] < 66) || (n + 1 < places.count && places[n + 1] - places[n] < 66), w: CGFloat = tight ? 20 : 62, gone = MovieModel.seconds(model.reel.cut(after: i))
                Button { model.restore(after: i) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: over == i ? "arrow.uturn.backward" : "arrow.left.and.right").font(.system(size: 8.5, weight: .bold))
                        if !tight { Text(over == i ? "되살리기" : gone).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).fixedSize() }
                    }
                    .foregroundStyle(.black.opacity(0.85)).frame(width: w, height: 20).background(over == i ? Color.clip : .white, in: Capsule()).shadow(color: .black.opacity(0.4), radius: 2.5, y: 1).contentShape(Capsule())
                }
                .buttonStyle(.plain).onHover { over = $0 ? i : over == i ? nil : over }
                .help("지운 \(gone) 되살리기").accessibilityLabel("지운 \(gone) 되살리기")
                .offset(x: places[n] - w / 2, y: -11).transition(still ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
            }
        }.animation(.easeOut(duration: 0.12), value: over)
    }
    /// 끄는 동안 재생 위치 위에 뜨는 때. 양 끝을 당길 때는 남길 길이를 보여 준다.
    private func bubble(_ x: CGFloat) -> some View {
        let trimming = target == .start || target == .end, t = trimming ? model.trim.length : max(0, model.reel.joined(model.time) - model.trim.start)
        return Text(trimming ? "\(MovieModel.seconds(t)) 남김" : String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)))
            .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.white).fixedSize().frame(width: 88, height: 22)
            .background(trimming ? Color.accentColor : .black.opacity(0.78), in: Capsule()).offset(x: x - 44, y: -29)
            .opacity(target == nil ? 0 : 1).animation(.easeOut(duration: 0.12), value: target == nil).allowsHitTesting(false).accessibilityHidden(true)
    }
    /// 재생 위치에 붙은 가위.
    @ViewBuilder private var scissors: some View {
        let on = model.near && !model.playing && model.canSplit && target == nil
        Button { model.split(); NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) } label: {
            HStack(spacing: 4) {
                Image(systemName: "scissors").font(.system(size: 12, weight: .semibold))
                if !MovieModel.knowsSplit { Text("나누기").font(.system(size: 11, weight: .semibold)).fixedSize() }
            }
            .foregroundStyle(.black.opacity(0.85)).frame(width: MovieModel.knowsSplit ? 26 : 70, height: 26).background(.white, in: Capsule())
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1).contentShape(Capsule())
        }
        .buttonStyle(Press()).help("여기서 나누기 (S)").accessibilityLabel("여기서 나누기")
        .opacity(on ? 1 : 0).scaleEffect(on || still ? 1 : 0.6, anchor: .bottom).allowsHitTesting(on)
        .animation(still ? nil : .snappy(duration: 0.16), value: on)
    }
    private struct Press: ButtonStyle {
        func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.86 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed) }
    }
    private func handle(_ symbol: String, _ h: CGFloat, _ c: Clip) -> some View {
        let on = c.id == model.pickedClip
        return Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(on ? .black : .white)
            .frame(width: grip, height: h).background(on ? Color.clip : .accentColor, in: RoundedRectangle(cornerRadius: 5)).allowsHitTesting(false)
    }
}

/// 고른 조각의 빠르기와 지우기.
struct ClipControls: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    private var clip: Clip? { model.reel.clips.first { $0.id == model.pickedClip } }
    var body: some View {
        HStack(spacing: 2) {
            if let c = clip {
                Text("조각 \(MovieModel.seconds(c.length)) · 빠르기").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).contentTransition(still ? .identity : .numericText()).padding(.trailing, 5)
                ForEach(Clip.rates, id: \.self) { r in
                    let on = c.rate == r
                    Button { model.setRate(c.id, r) } label: {
                        Text(ZoomLane.name(r)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(on ? Color.black : .primary.opacity(0.75)).frame(width: 42, height: 24)
                            .background(Color.clip.opacity(on ? 1 : 0), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("\(ZoomLane.name(r)) 빠르기로").accessibilityLabel("빠르기 \(ZoomLane.name(r))").accessibilityAddTraits(on ? .isSelected : [])
                }
                Button { model.removeClip(c.id) } label: { Image(systemName: "trash").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).disabled(!model.canRemoveClip).help("조각 지우기 (Delete)").accessibilityLabel("조각 지우기")
                Divider().frame(height: 16).padding(.horizontal, 6)
            }
        }
        .fixedSize().transition(.opacity)
        .disabled(model.progress != nil)
        .animation(still ? nil : .snappy(duration: 0.2), value: model.pickedClip)
        .background {
            Group {
                Button("") { model.split() }.keyboardShortcut("s", modifiers: []).disabled(!model.canSplit)
                // 손잡이를 당기는 것과 같은 일이라 단추로는 두지 않는다.
                Button("") { model.setStart(model.time) }.keyboardShortcut("[", modifiers: []).disabled(model.progress != nil)
                Button("") { model.setEnd(model.time) }.keyboardShortcut("]", modifiers: []).disabled(model.progress != nil)
                if let c = clip, model.progress == nil {
                    Button("") { model.removeClip(c.id) }.keyboardShortcut(.delete, modifiers: [])
                    Button("") { model.pickClip(nil) }.keyboardShortcut(.escape, modifiers: [])
                }
            }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}
