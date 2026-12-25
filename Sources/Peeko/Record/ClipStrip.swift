import AppKit
import SwiftUI

extension Color { static let clip = Color(red: 1, green: 0.79, blue: 0.2) }

/// 조각을 나누고 지우고 빨리 감는 일.
extension MovieModel {
    var canSplit: Bool { progress == nil && take == nil && reel.canSplit(time) }
    func split() { guard canSplit else { return }; stopPlaying(); hushed = false; edit { reel.split(time) } }
    func pickClip(_ id: UUID?) { pickedClip = id }
    var canRemoveClip: Bool { progress == nil && take == nil && reel.clips.count > 1 }
    func removeClip(_ id: UUID) { if canRemoveClip { stopPlaying(); edit { pinSays(id); reel.remove(id) } } }
    func restore(after i: Int) { guard progress == nil else { return }; stopPlaying(); edit { reel.restore(after: i) } }
    func setRate(_ id: UUID, _ r: Double) { guard progress == nil else { return }; stopPlaying(); edit { pinSays(id); reel.setRate(id, r) } }
    /// 재생선의 장면을 멈춰 둔다. 말이 화면보다 길 때 쓴다.
    /// 녹음하는 동안에는 멈췄다 이었다 한다. 단축키는 메뉴와 창이 함께 쓰므로 여기서 가른다.
    func freeze() {
        if take != nil { recital?.toggle(); return }
        guard progress == nil else { return }
        stopPlaying(); hushed = false
        var id = reel.clips.first { $0.isHold && time >= $0.start && time <= $0.end }?.id
        if id == nil { edit { id = reel.hold(at: time, 2) } }
        guard let id else { return }
        pickClip(id); follow(.clip)
    }
    var pickedHold: Clip? { reel.clips.first { $0.id == pickedClip && $0.isHold } }
    func setHold(_ id: UUID, _ s: Double) {
        guard progress == nil else { return }
        let s = min(Clip.holds.upperBound, max(Clip.holds.lowerBound, s))
        if before != nil { reel.setHold(id, s) } else { stopPlaying(); edit { reel.setHold(id, s) } }
    }
    func joinClip(_ i: Int) { edit { reel.join(i) } }
    static func seconds(_ s: Double) -> String { s < 60 ? String(format: "%.1f초", s) : String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// 썸네일 띠. 양 끝을 당겨 자르고, 재생 위치에서 나누고, 조각을 골라 지우거나 빨리 감는다.
struct MovieTimeline: View {
    let model: MovieModel
    @LocalState private var target: Target?
    @LocalState private var over: Int?
    @LocalState private var pointed: UUID?
    @LocalState private var snapped: Double?
    /// 손잡이를 잡은 곳에서 실제 끝까지의 거리. 잡는 순간 끝이 포인터로 튀지 않게 한다.
    @LocalState private var hold: CGFloat = 0
    /// 재생선의 때를 잡았을 때의 위치.
    @LocalState private var grabbed: Double?
    @Environment(\.accessibilityReduceMotion) private var still
    private enum Target: Equatable { case start, end, head, hold(Clip) }
    static let grip: CGFloat = 12
    private var grip: CGFloat { Self.grip }

    var body: some View {
        GeometryReader { g in
            let ruler = model.ruler(g.size.width), h = g.size.height, per = ruler.per, reel = model.reel
            let x = { (t: Double) in ruler.x(reel.joined(t)) }
            let a = x(reel.clips[0].start), b = x(reel.clips.last!.end), stop = ruler.x(reel.total)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: g.size.width - grip * 2, height: h).offset(x: grip)
                let runs = Array(reel.runs.enumerated()), small = sliver(runs, ruler), few = small.isEmpty ? runs : runs.filter { !small.contains($0.offset) }
                if !small.isEmpty { slivers(small, h, ruler, x, g.size.width) }
                ForEach(few, id: \.element.id) { i, run in
                    piece(i, run, reel.clips[i], h, ruler, x(run.start) + (i > 0 ? 1.5 : 0))
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
                if let r = ruler.cut(ruler.x(0), a) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, r.w), height: h).offset(x: r.x).allowsHitTesting(false) }
                if let r = ruler.cut(b, stop) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, r.w), height: h).offset(x: r.x).allowsHitTesting(false) }
                handle("chevron.compact.left", h, reel.clips[0]).offset(x: a - grip)
                handle("chevron.compact.right", h, reel.clips.last!).offset(x: b)
                if model.zoomOn {
                    // 클릭이 아무리 많아도 한 장으로 그린다.
                    let at = Dots.spread(model.clicks.lazy.filter { !reel.isCut($0.t) }.map { x($0.t) }.filter { $0 > -8 && $0 < g.size.width + 8 })
                    Dots(at: at, size: 9).fill(.white).shadow(color: .black.opacity(0.35), radius: 1.5).overlay { Dots(at: at, size: 6).fill(Color(red: 0.98, green: 0.76, blue: 0.18)) }
                        .transition(.opacity).allowsHitTesting(false)
                }
                CalmMarks(model: model, x: x, height: h)
                Own { Capsule().fill(model.take?.hot == true ? Color.take : .head).frame(width: 3, height: h + 6).background { Capsule().fill(Color.headEdge).padding(-1) }.offset(x: x(model.time) - 1.5, y: -3).allowsHitTesting(false) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { v in
                if case .head = target, abs(v.translation.width) < 4, reel.clips.count > 1 {
                    // 조각이 하나뿐일 때는 위치만 옮긴다.
                    let t = reel.source(ruler.u(v.startLocation.x))
                    model.pickClip(reel.index(at: t).map { reel.clips[$0].id })
                    if model.pickedClip != nil { model.follow(.clip) }
                } else { model.endEdit() }
                target = nil; snapped = nil; model.letGo(); NSCursor.arrow.set()
            })
            .onContinuousHover { p in
                guard target == nil else { return }
                guard case let .active(at) = p else { pointed = nil; NSCursor.arrow.set(); return }
                let edge = holdEdge(at.x, ruler) || (at.x > a - grip - 6 && at.x < a + 3) || (at.x > b - 3 && at.x < b + grip + 6)
                (edge ? NSCursor.resizeLeftRight : .pointingHand).set()
                pointed = edge || reel.clips.count < 2 || at.x > stop ? nil : reel.index(at: reel.source(ruler.u(at.x))).map { reel.clips[$0].id }
            }
            .overlay(alignment: .topLeading) { seams(x) }
            .overlay(alignment: .topLeading) { Own {
                HeadTime(model: model, held: target != nil, grab: { by in
                    if grabbed == nil { grabbed = reel.joined(model.time); model.stopPlaying() }
                    target = .head
                    carry(by, g.size.width)
                }, drop: { grabbed = nil; target = nil; snapped = nil; model.letGo() }, away: ruler.shows(reel.joined(model.time)) ? 0 : x(model.time) < grip ? -1 : 1, back: { MovieModel.glide { model.reveal(reel.joined(model.time), g.size.width) } }, flipped: x(model.time) + HeadTime.reach > g.size.width)
                .modifier(Perch(x: x(model.time), width: g.size.width, inset: model.reach.stretched ? grip : 0)).opacity(trimming ? 0 : 1).allowsHitTesting(!trimming).animation(.easeOut(duration: 0.12), value: trimming)
            } }
            .overlay(alignment: .topLeading) { Own { bubble(x(model.time), g.size.width) } }
            .animation(still ? nil : .snappy(duration: 0.28), value: reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
        }
        .disabled(model.progress != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("남길 구간")
        .accessibilityValue(String(format: "%.1f초부터 %.1f초까지, 조각 %d개", model.trim.start, model.trim.end, model.reel.clips.count))
    }

    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per, reel = model.reel, a = ruler.x(reel.joined(reel.clips[0].start)), b = ruler.x(reel.joined(reel.clips.last!.end))
        if target == nil {
            let s = v.startLocation.x
            if holdEdge(s, ruler), let c = model.pickedHold { target = .hold(c); model.stopPlaying(); model.beginEdit(); NSCursor.resizeLeftRight.set(); return }
            target = s < a + 3 && s > a - grip - 6 ? .start : s > b - 3 && s < b + grip + 6 ? .end : .head
            hold = at(.start) ? s - a : at(.end) ? s - b : 0
            if at(.head) { model.stopPlaying() } else { model.beginEdit(); NSCursor.resizeLeftRight.set() }
        }
        // 손잡이를 누르기만 했으면 끝을 건드리지 않는다.
        if case let .hold(c) = target { model.setHold(c.id, ((c.length + Double(v.translation.width) * per) * 10).rounded() / 10); return }
        if !at(.head), abs(v.location.x - hold - (at(.start) ? a : b)) < 0.01 { return }
        var u = ruler.u(v.location.x - hold)
        // 이음매와 클릭한 때 가까이에서는 착 붙는다. 양 끝을 당길 때는 재생하던 위치에도 붙는다.
        if abs(v.translation.width) > 3 { u = snap(u, per) }
        let t = reel.source(max(0, u), before: at(.end))
        switch target! {
        case .start: model.setStart(t)
        case .end: model.setEnd(t)
        case .head: model.seek(t)
        case .hold: break
        }
        model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) }
    }

    private func at(_ t: Target) -> Bool { target == t }
    /// 고른 멈춘 장면의 오른쪽 끝. 당기면 멈춰 있는 시간이 바뀐다.
    private func holdEdge(_ x: CGFloat, _ ruler: Ruler) -> Bool { model.pickedHold.map { abs(x - ruler.x(model.reel.joined($0.end))) < 7 } ?? false }
    /// 재생선의 때를 잡아 끈다.
    private func carry(_ by: CGFloat, _ width: CGFloat) {
        guard let grabbed else { return }
        let per = model.ruler(width).per, u = min(model.reel.total, max(0, grabbed + Double(by + model.tow.slid) * per))
        model.seek(model.reel.source(snap(u, per)))
        model.pull(model.ruler(width).x(u), moved: by, width) { carry(by, width) }
    }

    private func snap(_ u: Double, _ per: Double) -> Double {
        let reel = model.reel, marks = reel.clips.dropFirst().map { reel.joined($0.start) } + model.clicks.filter { !reel.isCut($0.t) }.map { reel.joined($0.t) }
        let hit = marks.min { abs($0 - u) < abs($1 - u) }.flatMap { abs($0 - u) < 4 * per ? $0 : nil }
        if let hit, snapped != hit { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        snapped = hit
        return hit ?? u
    }

    /// 조각 하나. run은 앞뒤로 잘라 낸 곳까지, kept는 남긴 곳이다.
    @ViewBuilder private func piece(_ i: Int, _ run: Clip, _ kept: Clip, _ h: CGFloat, _ ruler: Ruler, _ left: CGFloat) -> some View {
        let first = i == 0, last = i == model.reel.clips.count - 1, per = ruler.per, w = max(1, CGFloat(run.length / per) - (first ? 0 : 1.5) - (last ? 0 : 1.5))
        // 아주 길어지면 보이는 만큼만 그린다. 아래의 자리는 모두 보이는 부분의 왼쪽 끝에서 잰다.
        if let view = ruler.cut(left, left + w) {
            let on = kept.id == model.pickedClip, tint = on ? Color.clip : .accentColor, skip = view.x - left
            let whole = CGFloat((kept.start - run.start) / run.rate / per) - (first ? grip : 0), until = w - CGFloat((run.end - kept.end) / run.rate / per) + (last ? grip : 0)
            let from = max(whole - skip, -Ruler.spill), to = min(until - skip, view.w + Ruler.spill), round: CGFloat = model.reel.clips.count > 1 ? 6 : 0
            ZStack(alignment: .topLeading) {
                tiles(run, h, ruler, skip, view.w).frame(width: view.w, height: h, alignment: .topLeading).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: round))
                Rectangle().fill(.white.opacity(pointed == kept.id && !on ? 0.16 : 0)).frame(width: view.w, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
                RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 3).frame(width: max(4, to - from), height: h).offset(x: from)
                // 짧은 조각에는 그림만 둔다.
                if kept.rate != 1, to - from > 26 {
                    HStack(spacing: 3) { Image(systemName: kept.isHold ? "pause.fill" : "forward.fill").font(.system(size: 8.5)); if to - from > 50 { Text(kept.isHold ? MovieModel.seconds(kept.length) : ZoomLane.name(kept.rate)) } }.font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white).fixedSize()
                        .padding(.horizontal, to - from > 50 ? 6 : 4).frame(height: 18).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).offset(x: max(from, -view.x) + (first ? grip : 0) + (to - from > 50 ? 6 : 4), y: h - 24).transition(.opacity)
                }
            }
            .frame(width: view.w, height: h, alignment: .topLeading).contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: pointed)
            .contextMenu { menu(i, kept) }
            .accessibilityElement().accessibilityLabel("조각 \(i + 1)\(kept.isHold ? ", 멈춘 장면" : kept.rate == 1 ? "" : ", \(ZoomLane.name(kept.rate)) 빠르게")").accessibilityValue(MovieModel.seconds(kept.length))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.pickClip(kept.id); model.seek(kept.start) }
            .accessibilityAction(named: "지우기") { model.removeClip(kept.id) }
            .offset(x: view.x)
        }
    }
    /// 조각이 아주 많을 때, 너무 좁아 손잡이도 이름도 둘 수 없는 조각들의 번호. 이들은 한 장으로 그린다. 누르고 고르는 일은 줄 전체가 맡으므로 그대로 된다.
    private func sliver(_ runs: [(offset: Int, element: Clip)], _ ruler: Ruler) -> Set<Int> {
        guard runs.count > 40 else { return [] }
        return Set(runs.lazy.filter { i, r in i > 0 && i < runs.count - 1 && r.id != model.pickedClip && CGFloat(r.length / ruler.per) < 24 }.map(\.offset))
    }
    private func slivers(_ which: Set<Int>, _ h: CGFloat, _ ruler: Ruler, _ x: @escaping (Double) -> CGFloat, _ width: CGFloat) -> some View {
        let clips = model.reel.clips, n = model.cells, pointed = pointed
        let all = which.sorted().compactMap { i -> (at: CGRect, kept: Clip, image: CGImage?)? in
            let c = clips[i], a = x(c.start), w = CGFloat(c.length / ruler.per)
            guard a + w > 0, a < width else { return nil }
            return (CGRect(x: a + 0.5, y: 0, width: max(1, w - 1), height: h), c, model.thumb(min(n - 1, Int((c.start + c.end) / 2 / model.duration * Double(n))), of: n))
        }
        return Canvas { g, _ in
            for p in all {
                let shape = Path(roundedRect: p.at, cornerRadius: min(3, p.at.width / 3))
                if let i = p.image {
                    let k = max(p.at.width / CGFloat(i.width), h / CGFloat(i.height)), s = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k)
                    var c = g; c.clip(to: shape); c.draw(Image(decorative: i, scale: 1), in: CGRect(x: p.at.midX - s.width / 2, y: (h - s.height) / 2, width: s.width, height: s.height))
                }
                if p.kept.id == pointed { g.fill(shape, with: .color(.white.opacity(0.3))) }
                let line = min(2, max(0.5, p.at.width / 6))
                g.stroke(Path(roundedRect: p.at.insetBy(dx: line / 2, dy: line / 2), cornerRadius: min(3, p.at.width / 3)), with: .color(.accentColor), lineWidth: line)
            }
        }
        .frame(width: width, height: h).allowsHitTesting(false).accessibilityElement().accessibilityLabel("조각 \(which.count)개. 시간 줄을 늘리면 하나씩 보입니다")
    }
    /// k번째 칸에 보일 그림의 번호.
    static func cell(_ k: Int, _ step: Double, _ run: Clip, _ duration: Double, _ n: Int) -> Int {
        let middle = min(run.end, max(run.start, (Double(k) + 0.5) * step))
        return min(n - 1, Int(middle / duration * Double(n)))
    }
    /// 썸네일은 원본의 때에 맞춰 놓는다. 나누어도 그림이 움직이지 않고, 빨리 감아도 찌그러지지 않는다. 늘리면 그림이 촘촘해진다.
    private func tiles(_ run: Clip, _ h: CGFloat, _ ruler: Ruler, _ skip: CGFloat, _ w: CGFloat) -> some View {
        let n = model.cells, per = ruler.per, step = model.duration / Double(n) * run.rate, wide = CGFloat(model.duration / Double(n) / per)
        let a = run.start + Double(skip) * per * run.rate, b = min(run.end, a + Double(w) * per * run.rate)
        let k0 = Int((a / step).rounded(.down)), k1 = max(k0 + 1, Int((b / step - 1e-6).rounded(.up)))
        return ZStack(alignment: .topLeading) {
            ForEach(k0..<k1, id: \.self) { k in
                if let image = model.thumb(Self.cell(k, step, run, model.duration, n), of: n) {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: wide, height: h).clipped()
                        .offset(x: CGFloat((Double(k) * step - run.start) / run.rate / per) - skip)
                }
            }
        }
    }
    @ViewBuilder private func menu(_ i: Int, _ c: Clip) -> some View {
        Button("재생 위치에서 나누기") { model.split() }.keyboardShortcut("s", modifiers: []).disabled(!model.splits)
        Button("재생 위치 앞을 모두 버리기") { model.setStart(model.time) }.keyboardShortcut("[", modifiers: [])
        Button("재생 위치 뒤를 모두 버리기") { model.setEnd(model.time) }.keyboardShortcut("]", modifiers: [])
        Divider()
        Button("재생 위치에서 장면 멈춰 두기") { model.freeze() }.keyboardShortcut("h", modifiers: [])
        if !c.isHold { Menu("빠르기") {
            ForEach([1, 1.5, 2, 3, 4], id: \.self) { r in Toggle(ZoomLane.name(r), isOn: Binding(get: { c.rate == r }, set: { _ in model.setRate(c.id, r) })) }
        } }
        if model.reel.canJoin(i) { Button("뒤 조각과 붙이기") { model.joinClip(i) } }
        if model.reel.canJoin(i - 1) { Button("앞 조각과 붙이기") { model.joinClip(i - 1) } }
        Divider()
        Button(c.isHold ? "멈춤 빼기" : "조각 지우기", role: .destructive) { model.removeClip(c.id) }.disabled(!model.canRemoveClip)
    }
    /// 지운 곳의 이음매. 누르면 되살린다.
    private func seams(_ x: @escaping (Double) -> CGFloat) -> some View {
        let clips = model.reel.clips, cuts = clips.indices.filter { model.reel.cut(after: $0) > 0.02 }, places = cuts.map { x(clips[$0 + 1].start) }
        // 이음매가 아주 많으면 겹쳐서 누를 수 없으므로, 누를 수 있는 간격으로만 두고 나머지는 금으로 보인다. 늘리면 모두 나온다.
        var last = -CGFloat.infinity; let many = cuts.count > 40, all = model.stripWidth
        let shown = Array(cuts.enumerated()).filter { n, _ in
            guard many else { return true }
            guard places[n] > -40, places[n] < all + 40, places[n] - last >= 24 else { return false }
            last = places[n]; return true
        }
        return ZStack(alignment: .topLeading) {
            if shown.count < cuts.count { Dots(at: Dots.spread(places.filter { $0 > 0 && $0 < all }), size: 3).fill(.white.opacity(0.85)).frame(width: all, height: 6).offset(y: -3).allowsHitTesting(false) }
            ForEach(shown, id: \.element) { n, i in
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
                .offset(x: places[n] - w / 2, y: -7).transition(still ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
            }
        }.animation(.easeOut(duration: 0.12), value: over)
    }
    /// 양 끝을 당기는 동안 그 위에 뜨는 남길 길이. 그동안 재생선의 때는 숨는다.
    private func bubble(_ x: CGFloat, _ width: CGFloat) -> some View {
        Text("\(MovieModel.seconds(model.trim.length)) 남김").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white).fixedSize()
            .padding(.horizontal, 10).frame(height: HeadTime.height).background(Color.accentColor, in: Capsule())
            .modifier(Perch(x: x, width: width, inset: model.reach.stretched ? grip : 0)).opacity(trimming ? 1 : 0).animation(.easeOut(duration: 0.12), value: trimming).allowsHitTesting(false).accessibilityHidden(true)
    }
    private var trimming: Bool { target == .start || target == .end }
    private func handle(_ symbol: String, _ h: CGFloat, _ c: Clip) -> some View {
        let on = c.id == model.pickedClip
        return Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(on ? .black : .white)
            .frame(width: grip, height: h).background(on ? Color.clip : .accentColor, in: RoundedRectangle(cornerRadius: 5)).allowsHitTesting(false)
    }
}

