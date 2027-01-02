import AppKit
import SwiftUI

/// 영상을 이어 붙이고, 가운데에 끼우고, 조각의 순서를 바꾸는 일.
extension MovieModel {
    /// 조각들이 만나는 때(원본의 때). 맨 앞과 맨 뒤를 넣어 조각보다 하나 많다. 지운 곳이 있으면 두 영상이 만나는 곳을 먼저 본다.
    var borders: [Double] {
        let c = reel.clips
        return [0] + c.indices.dropFirst().map { i in stock.edges.first { $0 >= c[i - 1].end - 1e-6 && $0 <= c[i].start + 1e-6 } ?? c[i].start } + [duration]
    }
    /// 이은 때에서 조각들이 만나는 자리. 양 끝은 남긴 구간의 끝이다.
    var joints: [Double] { let c = reel.clips; return [reel.joined(c[0].start)] + c.dropFirst().map { reel.joined($0.start) } + [reel.joined(c[c.count - 1].end)] }

    /// 끼워 넣을 자리. at은 이은 때, index는 앞에 놓일 조각의 수. inside면 그 조각을 나누고 들어간다.
    struct Gate: Equatable { var at: Double, index: Int, inside = false }
    /// 가리킨 곳에서 가장 알맞은 자리. 조각의 끝 가까이에서는 끝에 붙고, 조각 안이면 그 자리를 벌린다.
    func gate(_ u: Double, near: Double) -> Gate {
        let j = joints, k = j.indices.min { abs(j[$0] - u) < abs(j[$1] - u) }!, end = Gate(at: j[k], index: k)
        guard abs(j[k] - u) > near, let i = j.indices.dropLast().first(where: { u > j[$0] && u < j[$0 + 1] }), !reel.clips[i].isHold, reel.canSplit(reel.source(u)) else { return end }
        return Gate(at: u, index: i + 1, inside: true)
    }

    /// 벌어진 자리의 폭. 그만큼 나머지 조각이 좁아져 줄의 폭은 그대로다.
    func opening(_ width: CGFloat) -> CGFloat { gate == nil ? 0 : min(110, max(48, width * 0.2)) }
    func squeezed(_ width: CGFloat) -> Ruler {
        let r = ruler(width), gap = opening(width), room = width - r.grip * 2
        guard gap > 0, !reach.stretched, room > gap * 2 else { return r }
        // 줄을 다 채우지 않은 영상은 빈 곳부터 쓴다.
        let long = CGFloat(reel.total / r.per), k = min(1, (room - gap) / max(1, long))
        return Ruler(width: r.width, grip: r.grip, per: r.per / Double(k), lead: r.lead)
    }
    /// '여기에 넣기'의 가운데. 줄 끝에서는 안쪽에 머문다.
    static let sign: CGFloat = 42
    func sign(_ g: Gate, _ width: CGFloat) -> CGFloat { min(width - Self.sign, max(Self.sign, squeezed(width).x(g.at) + opening(width) / 2)) }

    // MARK: 이어 붙이기

    func chooseMovie() {
        guard progress == nil, take == nil else { return }
        stopPlaying()
        let p = NSOpenPanel()
        p.allowedContentTypes = MovieEditor.types; p.allowsMultipleSelection = true; p.message = L("뒤에 이어 붙일 동영상을 고르세요"); p.prompt = L("이어 붙이기")
        if AppWindows.ask(p) == .OK { join(p.urls) }
    }
    /// 고른 차례대로 넣는다. 자리를 주지 않으면 맨 뒤에 붙인다. 하나씩 취소할 수 있다.
    func join(_ files: [URL], at gate: Gate? = nil) {
        let files = files.filter(Joined.canAdd)
        guard progress == nil, take == nil, !files.isEmpty else { return }
        finishWriting(); stopPlaying()
        let last = joinWork
        joinWork = Task { [weak self] in
            await last?.value
            var gate = gate
            for f in files {
                guard let self, !self.closed, self.progress == nil else { break }
                self.joining = MovieModel.title(f)
                self.gate = gate ?? Gate(at: self.trim.end, index: self.reel.clips.count)
                do {
                    let name = try await Task.detached(priority: .userInitiated) { try Joined.add(f) }.value
                    if self.pieces[name] == nil { self.pieces[name] = await Piece.load(Joined.url(name), joined: true) }
                    guard let p = self.pieces[name] else { throw CaptureError(L("읽을 수 없는 동영상입니다.")) }
                    guard !self.closed, self.progress == nil else { break }
                    self.insert(Splice(file: name, name: MovieModel.title(f), start: 0, end: p.seconds), at: gate)
                    // 여럿을 한자리에 넣으면 고른 차례대로 놓인다.
                    if let g = gate { gate = Gate(at: self.joints[g.index + 1], index: g.index + 1) }
                } catch { HUD.show(L("이어 붙이지 못했습니다: \((error as? CaptureError)?.localizedDescription ?? error.localizedDescription)")) }
            }
            self?.joining = nil; self?.gate = nil
        }
    }
    private func insert(_ s: Splice, at gate: Gate?) {
        let made = Clip(start: 0, end: s.length)
        self.gate = nil
        edit {
            var t = duration
            if let g = gate, g.index <= reel.clips.count, !(g.index == reel.clips.count && !g.inside) {
                if g.inside { t = reel.source(g.at); reel.split(t) } else { t = borders[g.index] }
            }
            says = Say.split(says, reel, at: t)
            let (next, shift) = stock.adding(s, at: t)
            var w = whole; w.move(shift, from: stock); w.stock = next.all
            w.clips = ((w.clips ?? []) + [Clip(id: made.id, start: t, end: t + s.length)]).sorted { $0.start < $1.start }
            wear(w)
        }
        pickClip(made.id); seek(reel.clips.first { $0.id == made.id }?.start ?? time)
    }
    /// 조각을 모두 적은 지금의 편집. 나누지 않은 영상도 조각 하나로 적어야 때를 옮길 수 있다.
    private var whole: MovieNote.Work { var w = now; w.clips = reel.clips; return w }

    // MARK: 순서와 빼기

    /// 들어 옮기는 동안에는 두 조각에 걸친 것을 더 많이 걸친 쪽만 보여 준다. 놓으면 그렇게 남는다.
    func held(_ a: Double, _ b: Double) -> (Double, Double) {
        guard carry != nil, let c = reel.clips.max(by: { min(b, $0.end) - max(a, $0.start) < min(b, $1.end) - max(a, $1.start) - 1e-6 }), min(b, c.end) > max(a, c.start) else { return (a, b) }
        return (max(a, c.start), min(b, c.end))
    }
    struct Carry: Equatable { var from: Int, to: Int }
    /// 조각을 들어 옮기는 동안 이은 때 u에 있는 것이 밀려나는 폭(초).
    func drift(_ u: Double) -> Double {
        guard let c = carry else { return 0 }
        let runs = reel.runs; guard runs.indices.contains(c.from) else { return 0 }
        var at: [Double] = [], t = 0.0; for r in runs { at.append(t); t += r.length }
        guard let i = runs.indices.last(where: { at[$0] <= u + 1e-6 }) else { return 0 }
        var order = Array(runs.indices); order.remove(at: c.from); order.insert(c.from, at: min(c.to, order.count))
        return order.prefix { $0 != i }.reduce(0) { $0 + runs[$1].length } - at[i]
    }

    /// 고른 조각의 번호. 멈춘 장면은 앞뒤 장면에 붙어 있어 따로 옮기지 않는다.
    var movable: Int? { guard progress == nil, take == nil, reel.clips.count > 1, let i = reel.clips.firstIndex(where: { $0.id == pickedClip }), !reel.clips[i].isHold else { return nil }; return i }

    /// i번째 조각을 옮긴다. to는 그 조각을 뺀 나머지에서의 차례.
    func moveClip(_ i: Int, to: Int) {
        guard progress == nil, take == nil, reel.clips.indices.contains(i), to != i, to >= 0, to < reel.clips.count else { return }
        stopPlaying()
        let id = reel.clips[i].id
        edit {
            let b = borders
            for t in b.dropFirst().dropLast() { says = Say.split(says, reel, at: t) }
            var order = Array(reel.clips.indices); order.remove(at: i); order.insert(i, at: to)
            let (next, shift) = stock.ordering(order.map { b[$0]...b[$0 + 1] })
            var w = whole; w.move(shift, from: stock); w.stock = next.isPlain ? nil : next.all
            wear(w)
        }
        pickClip(id)
        if let c = reel.clips.first(where: { $0.id == id }) { seek(c.start) }
    }
    /// 이 조각이 이어 붙인 영상 하나를 혼자 보여 주고 있으면 그 번호. 이런 조각은 빼면 자리까지 없어진다.
    func alone(_ id: UUID) -> Int? {
        guard !stock.isPlain, stock.all.count > 1, let c = reel.clips.first(where: { $0.id == id }), !c.isHold else { return nil }
        let i = stock.index(at: (c.start + c.end) / 2), r = stock.range(i)
        guard stock.all[i].file != nil || stock.all[i].start < 1e-6 && abs(stock.all[i].end - main.seconds) < 1e-6 else { return nil }
        return reel.clips.contains { $0.id != id && $0.end > r.lowerBound + 1e-6 && $0.start < r.upperBound - 1e-6 } ? nil : i
    }
    func takeOut(_ i: Int) {
        let (next, shift) = stock.removing(i), r = stock.range(i)
        for t in [r.lowerBound, r.upperBound] where t > 0 && t < duration { says = Say.split(says, reel, at: t) }
        var w = whole; w.move(shift, from: stock); w.stock = next.isPlain ? nil : next.all
        wear(w)
    }
    /// 고른 조각의 이름과 화면. 이어 붙인 것이 없으면 이름은 창에 이미 있다.
    func source(of c: Clip) -> (index: Int, name: String, odd: Bool, fills: Bool)? {
        guard !stock.isPlain else { return nil }
        let i = stock.index(at: (c.start + c.end) / 2), s = stock.all[i], p = basis.pieces[i]
        return (i, s.file == nil ? MovieModel.title(url) : s.name ?? L("동영상"), Piece.seat(p.size, in: size, fills: false) != .unit, s.fills == true)
    }
    func setFills(_ i: Int, _ on: Bool) {
        guard progress == nil, stock.all.indices.contains(i), (stock.all[i].fills == true) != on else { return }
        let p = basis.pieces[i], next = stock.filling(i, on)
        edit { var w = whole; w.refill(i, stock, from: basis.seats[i], to: Piece.seat(p.size, in: size, fills: on)); w.stock = next.all; wear(w) }
    }
}

extension View {
    /// 조각을 옮기는 동안 그 위에 놓인 것도 함께 자리를 옮긴다.
    func rides(_ m: MovieModel, _ u: Double, _ per: Double) -> some View { modifier(Riding(model: m, u: u, per: per)) }
}
private struct Riding: ViewModifier {
    let model: MovieModel, u: Double, per: Double
    @Still private var still
    func body(content: Content) -> some View {
        let d = model.carry == nil ? 0 : model.drift(u)
        content.offset(x: CGFloat(d / per)).opacity(d == 0 ? 1 : 0.8).animation(still || model.carry == nil ? nil : .snappy(duration: 0.22), value: d)
    }
}
