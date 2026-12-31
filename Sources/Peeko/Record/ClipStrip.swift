import AppKit
import SwiftUI

extension Color { static let clip = Color(red: 1, green: 0.79, blue: 0.2) }

/// 조각을 나누고 지우고 빨리 감는 일.
extension MovieModel {
    var canSplit: Bool { progress == nil && take == nil && reel.canSplit(time) }
    func split() { guard canSplit else { return }; stopPlaying(); hushed = false; edit { reel.split(time) } }
    func pickClip(_ id: UUID?) { pickedClip = id }
    var canRemoveClip: Bool { progress == nil && take == nil && reel.clips.count > 1 }
    func removeClip(_ id: UUID) { if canRemoveClip { stopPlaying(); edit { if let i = alone(id) { takeOut(i) } else { pinSays(id); reel.remove(id) } } } }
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
    static func seconds(_ s: Double) -> String { s < 60 ? String(format: L("%.1f초"), s) : String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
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
    /// 들어 옮기는 조각. to는 놓일 차례, x는 조각의 왼쪽 끝, grab은 조각 안에서 잡은 곳.
    @LocalState private var lift: Lift?
    @Still private var still
    @Environment(\.colorScheme) private var scheme
    private struct Lift: Equatable { var from: Int, to: Int, x: CGFloat, grab: CGFloat }
    private enum Target: Equatable { case start, end, head, hold(Clip), body(Int) }
    private static let half = UUID()
    /// 보여 줄 조각. 조각 안에 끼워 넣으려고 하면 그 자리에서 나눠 보인다.
    private var reel: Reel {
        guard let g = model.gate, g.inside else { return model.reel }
        var r = model.reel; r.split(model.reel.source(g.at), id: Self.half); return r
    }
    static let grip: CGFloat = 12
    private var grip: CGFloat { Self.grip }

    var body: some View {
        GeometryReader { g in
            let ruler = model.squeezed(g.size.width), h = g.size.height, film = film(h), reel = reel, gate = model.gate, gap = model.opening(g.size.width), lift = lift
            /// 벌어진 자리의 뒤에 있는 것은 그만큼 밀려 보인다.
            let push = { (u: Double) -> CGFloat in gate.map { u > $0.at + 1e-6 || $0.index == 0 ? gap : 0 } ?? 0 }
            let x = { (t: Double) in let u = reel.joined(t); return ruler.x(u) + push(u) }
            let a = x(reel.clips[0].start), b = x(reel.clips.last!.end), stop = ruler.x(reel.total) + (gate == nil ? 0 : gap)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: g.size.width - grip * 2, height: h).offset(x: grip)
                let runs = Array(reel.runs.enumerated()), small = sliver(runs, ruler), few = small.isEmpty ? runs : runs.filter { !small.contains($0.offset) }
                if !small.isEmpty { slivers(small, h, ruler, x, g.size.width) }
                ForEach(few, id: \.element.id) { i, run in
                    piece(i, run, reel.clips[i], h, ruler, left(i, ruler) + (gate.map { i >= $0.index ? gap : 0 } ?? 0) + (i > 0 ? 1.5 : 0))
                        .compositingGroup().shadow(color: .black.opacity(lift?.from == i ? 0.35 : 0), radius: 7, y: 4).offset(y: lift?.from == i ? -7 : 0).zIndex(lift?.from == i ? 2 : 0)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
                if let gate, let r = ruler.cut(ruler.x(gate.at) + 3, ruler.x(gate.at) + gap - 3) {
                    // 양 끝에서는 손잡이만큼 비켜 놓는다.
                    slot(r.w, h).offset(x: gate.inside ? r.x : gate.index == 0 ? r.x - grip : gate.index == reel.clips.count ? r.x + grip : r.x).transition(.opacity)
                }
                if let lift, let s = berth(lift, ruler), let r = ruler.cut(s.x, s.x + s.w) { slot(r.w, h).offset(x: r.x).zIndex(1) }
                if lift == nil {
                if let r = ruler.cut(ruler.x(0) + (gate?.index == 0 ? gap : 0), a) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, r.w), height: h).offset(x: r.x).allowsHitTesting(false) }
                if let r = ruler.cut(b, gate?.index == reel.clips.count ? b : stop) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, r.w), height: h).offset(x: r.x).allowsHitTesting(false) }
                handle("chevron.compact.left", h, reel.clips[0]).offset(x: a - grip)
                handle("chevron.compact.right", h, reel.clips.last!).offset(x: b)
                }
                if model.zoomOn, lift == nil, gate == nil {
                    // 클릭이 아무리 많아도 한 장으로 그린다.
                    // 누른 곳은 그림의 가운데에 찍는다.
                    let at = Dots.spread(model.clicks.lazy.filter { !reel.isCut($0.t) }.map { x($0.t) }.filter { $0 > -8 && $0 < g.size.width + 8 })
                    Dots(at: at, size: 9).fill(.white).shadow(color: .black.opacity(0.35), radius: 1.5).overlay { Dots(at: at, size: 6).fill(Color(red: 0.98, green: 0.76, blue: 0.18)) }
                        .frame(height: film).transition(.opacity).allowsHitTesting(false)
                }
                CalmMarks(model: model, x: x, height: h)
                if lift == nil, gate == nil { HuntShade(model: model, x: x, height: h) }
                Own { Capsule().fill(model.take?.hot == true ? Color.take : .head).frame(width: 3, height: h + 6).background { Capsule().fill(Color.headEdge).padding(-1) }.offset(x: x(model.time) - 1.5, y: -3).opacity(lift == nil ? 1 : 0).allowsHitTesting(false) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { v in
                if case .body(let i) = target {
                    if let l = lift { withAnimation(still ? nil : .snappy(duration: 0.28)) { self.lift = nil; model.carry = nil; model.moveClip(l.from, to: l.to) } }
                    else { model.seek(model.reel.source(ruler.u(v.startLocation.x))); model.pickClip(model.reel.clips[min(i, model.reel.clips.count - 1)].id); model.follow(.clip) }
                } else if case .head = target, abs(v.translation.width) < 4, reel.clips.count > 1 {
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
                (edge ? NSCursor.resizeLeftRight : grabs(at.x, ruler) != nil ? .openHand : .pointingHand).set()
                pointed = edge || reel.clips.count < 2 || at.x > stop ? nil : reel.index(at: reel.source(ruler.u(at.x))).map { reel.clips[$0].id }
            }
            .overlay(alignment: .topLeading) { if gate == nil, lift == nil { seams(x) } }
            .overlay(alignment: .topLeading) { Own {
                HeadTime(model: model, held: target != nil, grab: { by in
                    if grabbed == nil { grabbed = reel.joined(model.time); model.stopPlaying() }
                    target = .head
                    carry(by, g.size.width)
                }, drop: { grabbed = nil; target = nil; snapped = nil; model.letGo() }, away: ruler.shows(reel.joined(model.time)) ? 0 : x(model.time) < grip ? -1 : 1, back: { MovieModel.glide { model.reveal(reel.joined(model.time), g.size.width) } }, flipped: x(model.time) + HeadTime.reach > g.size.width)
                .modifier(Perch(x: x(model.time), width: g.size.width, inset: model.reach.stretched ? grip : 0)).opacity(trimming || gate != nil || lift != nil ? 0 : 1).allowsHitTesting(!trimming && gate == nil && lift == nil).animation(.easeOut(duration: 0.12), value: trimming)
            } }
            .overlay(alignment: .topLeading) { Own { bubble(x(model.time), g.size.width) } }
            .overlay(alignment: .topLeading) {
                // 자리는 알약의 가운데로 잡는다. 줄 끝에서는 안쪽에 머문다.
                if let gate {
                    Text(model.joining == nil ? "여기에 넣기" : "넣는 중").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).fixedSize()
                        .padding(.horizontal, 11).frame(height: HeadTime.height).background(Color.accentColor, in: Capsule())
                        .position(x: model.sign(gate, g.size.width), y: HeadTime.height / 2 - Perch.room).allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(still ? nil : .snappy(duration: 0.28), value: model.waves)
            .animation(still ? nil : .snappy(duration: 0.24), value: model.gate).animation(still || lift == nil ? nil : .snappy(duration: 0.22), value: lift?.to)
            .animation(still ? nil : .snappy(duration: 0.28), value: reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
        }
        .disabled(model.progress != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("남길 구간")
        .accessibilityValue(String(format: L("%.1f초부터 %.1f초까지, 조각 %d개"), model.trim.start, model.trim.end, model.reel.clips.count))
    }

    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per, reel = model.reel, a = ruler.x(reel.joined(reel.clips[0].start)), b = ruler.x(reel.joined(reel.clips.last!.end))
        if target == nil {
            let s = v.startLocation.x
            if holdEdge(s, ruler), let c = model.pickedHold { target = .hold(c); model.stopPlaying(); model.beginEdit(); NSCursor.resizeLeftRight.set(); return }
            if let i = grabs(s, ruler) { target = .body(i); model.stopPlaying(); return }
            target = s < a + 3 && s > a - grip - 6 ? .start : s > b - 3 && s < b + grip + 6 ? .end : .head
            hold = at(.start) ? s - a : at(.end) ? s - b : 0
            if at(.head) { model.stopPlaying() } else { model.beginEdit(); NSCursor.resizeLeftRight.set() }
        }
        if case let .body(i) = target { carryClip(i, v, width); return }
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
        case .hold, .body: break
        }
        model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) }
    }

    private func at(_ t: Target) -> Bool { target == t }

    // MARK: 조각 옮기기

    /// 고른 조각의 안쪽을 가리키면 그 번호. 양 끝의 손잡이는 당기는 데 쓴다.
    private func grabs(_ x: CGFloat, _ ruler: Ruler) -> Int? {
        guard let i = model.movable else { return nil }
        let c = model.reel.clips[i], a = ruler.x(model.reel.joined(c.start)), b = ruler.x(model.reel.joined(c.end))
        return x > a + (i == 0 ? 3 : 0) && x < b - (i == model.reel.clips.count - 1 ? 3 : 0) ? i : nil
    }
    private func carryClip(_ i: Int, _ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), runs = model.reel.runs, home = runs.map { ruler.x(model.reel.joined($0.start)) }, wide = runs.map { CGFloat($0.length / ruler.per) }
        guard runs.indices.contains(i) else { return }
        if lift == nil { guard abs(v.translation.width) > 4 else { return }; lift = Lift(from: i, to: i, x: home[i], grab: v.startLocation.x - home[i]); NSCursor.closedHand.set() }
        guard var l = lift else { return }
        l.x = v.location.x - l.grab
        // 이웃의 절반을 넘어서면 자리를 바꾼다.
        let left = l.x, right = l.x + wide[i]
        l.to = i - runs.indices.filter { $0 < i && left < home[$0] + wide[$0] / 2 }.count + runs.indices.filter { $0 > i && right > home[$0] + wide[$0] / 2 }.count
        if l.to != lift?.to { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        lift = l; if model.carry?.to != l.to { model.carry = .init(from: i, to: l.to) }
        model.pull(v.location.x, moved: v.translation.width, width) { carryClip(i, v, width) }
    }
    /// i번째 조각의 왼쪽 끝. 들어 옮기는 동안에는 바뀐 차례대로 놓는다.
    private func left(_ i: Int, _ ruler: Ruler) -> CGFloat {
        let reel = reel, runs = reel.runs
        guard let l = lift, runs.indices.contains(l.from) else { return ruler.x(reel.joined(runs[i].start)) }
        if i == l.from { return l.x }
        return ruler.x(0) + placed(l, runs).prefix { $0 != i }.reduce(0) { $0 + CGFloat(runs[$1].length / ruler.per) }
    }
    private func placed(_ l: Lift, _ runs: [Clip]) -> [Int] { var o = Array(runs.indices); o.remove(at: l.from); o.insert(l.from, at: min(l.to, o.count)); return o }
    /// 들고 있는 조각이 놓일 자리.
    private func berth(_ l: Lift, _ ruler: Ruler) -> (x: CGFloat, w: CGFloat)? {
        let runs = model.reel.runs; guard runs.indices.contains(l.from) else { return nil }
        return (ruler.x(0) + placed(l, runs).prefix { $0 != l.from }.reduce(0) { $0 + CGFloat(runs[$1].length / ruler.per) } + 2, CGFloat(runs[l.from].length / ruler.per) - 4)
    }
    private func slot(_ w: CGFloat, _ h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.14)).overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3.5])) }
            .frame(width: max(4, w), height: h).allowsHitTesting(false)
    }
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
    /// 그림의 높이. 소리가 있으면 아래에 물결이 들어갈 만큼 비운다. 조각 전체의 높이는 그대로다.
    private func film(_ h: CGFloat) -> CGFloat { model.waves ? h - FilmWave.height : h }
    @ViewBuilder private func piece(_ i: Int, _ run: Clip, _ kept: Clip, _ h: CGFloat, _ ruler: Ruler, _ left: CGFloat) -> some View {
        // 들어 옮기는 동안에는 손잡이가 없어, 양 끝의 조각도 제 폭만 차지한다.
        let grip = lift == nil ? grip : 0, count = reel.clips.count, first = i == 0, last = i == count - 1, per = ruler.per, w = max(1, CGFloat(run.length / per) - (first ? 0 : 1.5) - (last ? 0 : 1.5))
        // 아주 길어지면 보이는 만큼만 그린다. 아래의 자리는 모두 보이는 부분의 왼쪽 끝에서 잰다.
        if let view = ruler.cut(left, left + w) {
            let on = kept.id == model.pickedClip, tint = on ? Color.clip : .accentColor, skip = view.x - left
            let whole = CGFloat((kept.start - run.start) / run.rate / per) - (first ? grip : 0), until = w - CGFloat((run.end - kept.end) / run.rate / per) + (last ? grip : 0)
            let from = max(whole - skip, -Ruler.spill), to = min(until - skip, view.w + Ruler.spill), round: CGFloat = count > 1 ? 6 : 0
            ZStack(alignment: .topLeading) {
                let film = film(h)
                ZStack(alignment: .topLeading) {
                    tiles(run, film, ruler, skip, view.w).frame(width: view.w, height: film, alignment: .topLeading).background(.quaternary).clipped()
                    if model.waves { FilmWave(swells: model.swells, levels: model.levels, run: run, per: per, skip: skip).equatable().frame(width: view.w, height: FilmWave.height).offset(y: film).transition(.move(edge: .bottom)) }
                }.frame(width: view.w, height: h, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: round))
                Rectangle().fill(.white.opacity(pointed == kept.id && !on ? 0.16 : 0)).frame(width: view.w, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
                RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 3).frame(width: max(4, to - from), height: h).offset(x: from)
                // 짧은 조각에는 그림만 둔다.
                if kept.rate != 1, to - from > 26 {
                    HStack(spacing: 3) { Image(systemName: kept.isHold ? "pause.fill" : "forward.fill").font(.system(size: 8.5)); if to - from > 50 { Text(kept.isHold ? MovieModel.seconds(kept.length) : ZoomLane.name(kept.rate)) } }.font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white).fixedSize()
                        .padding(.horizontal, to - from > 50 ? 6 : 4).frame(height: 18).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).offset(x: max(from, -view.x) + (first ? grip : 0) + (to - from > 50 ? 6 : 4), y: film - 24).transition(.opacity)
                }
            }
            .frame(width: view.w, height: h, alignment: .topLeading).contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: pointed)
            .contextMenu { menu(i, kept) }
            .accessibilityElement().accessibilityLabel("조각 \(i + 1)\(kept.isHold ? L(", 멈춘 장면") : kept.rate == 1 ? "" : L(", \(ZoomLane.name(kept.rate)) 빠르게"))").accessibilityValue(MovieModel.seconds(kept.length))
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
        let clips = model.reel.clips, n = model.cells, pointed = pointed, film = film(h), waves = model.waves, swells = model.swells, levels = model.levels, per = ruler.per, dark = scheme == .dark
        let all = which.sorted().compactMap { i -> (at: CGRect, kept: Clip, image: CGImage?)? in
            let c = clips[i], a = x(c.start), w = CGFloat(c.length / ruler.per)
            guard a + w > 0, a < width else { return nil }
            return (CGRect(x: a + 0.5, y: 0, width: max(1, w - 1), height: h), c, model.thumb(at: (c.start + c.end) / 2, of: n))
        }
        return Canvas { g, _ in
            for p in all {
                let shape = Path(roundedRect: p.at, cornerRadius: min(3, p.at.width / 3))
                if let i = p.image {
                    let k = max(p.at.width / CGFloat(i.width), film / CGFloat(i.height)), s = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k)
                    var c = g; c.clip(to: shape); c.draw(Image(decorative: i, scale: 1), in: CGRect(x: p.at.midX - s.width / 2, y: (film - s.height) / 2, width: s.width, height: s.height))
                }
                if waves {
                    var c = g; c.clip(to: shape)
                    let r = CGRect(x: p.at.minX, y: film, width: p.at.width, height: h - film)
                    FilmWave.draw(c, FilmWave.path(swells, levels, p.kept, per: per, skip: 0, in: r), in: r, dark: dark)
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
                if let image = model.thumb(at: min(run.end - 1e-4, max(run.start, (Double(k) + 0.5) * step)), of: n) {
                    // 세로로 긴 영상은 한 칸에 여러 번 나란히 놓아, 가운데만 크게 잘려 보이지 않게 한다.
                    let own = h * CGFloat(image.width) / CGFloat(max(1, image.height)), n = own < h ? max(1, min(12, Int((wide / own).rounded()))) : 1
                    HStack(spacing: 0) { ForEach(0..<n, id: \.self) { _ in Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: wide / CGFloat(n), height: h).clipped() } }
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
        Button(model.looping ? "되풀이 멈추기" : "이 조각 되풀이해 보기") { if !model.looping { model.pickClip(c.id); model.follow(.clip) }; model.replay() }.keyboardShortcut("/", modifiers: [])
        Button("재생 위치에서 장면 멈춰 두기") { model.freeze() }.keyboardShortcut("h", modifiers: [])
        if !c.isHold { Menu("빠르기") {
            ForEach([1, 1.5, 2, 3, 4], id: \.self) { r in Toggle(ZoomLane.name(r), isOn: Binding(get: { c.rate == r }, set: { _ in model.setRate(c.id, r) })) }
        } }
        if !c.isHold, model.reel.clips.count > 1 {
            Button("앞으로 옮기기") { model.moveClip(i, to: i - 1) }.keyboardShortcut(.leftArrow, modifiers: .option).disabled(i == 0)
            Button("뒤로 옮기기") { model.moveClip(i, to: i + 1) }.keyboardShortcut(.rightArrow, modifiers: .option).disabled(i == model.reel.clips.count - 1)
        }
        if model.reel.canJoin(i) { Button("뒤 조각과 붙이기") { model.joinClip(i) } }
        if model.reel.canJoin(i - 1) { Button("앞 조각과 붙이기") { model.joinClip(i - 1) } }
        Divider()
        Button(c.isHold ? "멈춤 빼기" : model.alone(c.id) != nil ? "조각 빼기" : "조각 지우기", role: .destructive) { model.removeClip(c.id) }.disabled(!model.canRemoveClip)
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
                        if !tight { Text(over == i ? L("되살리기") : gone).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).fixedSize() }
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

