import AppKit
import AVFoundation
import SwiftUI

extension Color { static let sign = Color(red: 0.12, green: 0.6, blue: 0.54) }

/// 표시를 넣고 고치는 일.
extension MovieModel {
    var showsSigns: Bool { side == .sign || !signs.isEmpty }
    var pickedMark: Sign? { signs.first { $0.id == pickedSign } }
    func joined(_ s: Sign) -> (start: Double, end: Double) { (reel.joined(s.start), reel.joined(s.end)) }
    /// 이은 때로 옮긴 표시와 화면을 따라간 길. 거의 다 지워진 것은 뺀다.
    var signItems: [SignFilm.Item] {
        let all = signs, key = Placed.SignKey(reel: reelTurn, signs: settled.signs, glide: glideTurn, stock: stock)
        if let m = settled.items, m.key == key { return m.all }
        let made = all.compactMap { s -> SignFilm.Item? in
            let j = joined(s); guard j.end - j.start >= 0.2 else { return nil }
            return .init(sign: s, ride: ride(s), from: j.start, to: j.end >= reel.total - 0.02 ? .infinity : j.end)
        }.sorted { $0.sign.kind.rank < $1.sign.kind.rank }
        settled.items = (key, made); return made
    }
    func signFilm(card: CGSize, space: CGColorSpace) -> SignFilm? { SignFilm(signItems, reel: Reel(duration: duration, clips: reel.runs), card: card, source: size, space: space, still: false) }
    /// 시간 줄에서 놓일 줄.
    var signRows: [UUID: Int] {
        let all = signs, key = Placed.NoteKey(reel: 0, notes: settled.signs)
        if let m = settled.rows, m.key == key { return m.rows }
        let rows = Sign.rows(all, held: signHeld); settled.rows = (key, rows); return rows
    }
    var signTiers: Int { min(SignLane.most, max(1, (signRows.values.max() ?? 0) + 1)) }

    // MARK: 넣고 고치기

    /// 새 표시가 놓일 때(원본의 때). 가리기는 처음부터 끝까지다.
    func signSpan(_ k: Sign.Kind, at t: Double) -> (Double, Double) {
        if k == .veil { return (0, duration) }
        let u = reel.joined(t), start = max(0, min(u, reel.total - Sign.shortest)), end = min(reel.total, start + Sign.usual)
        return (reel.source(start), max(reel.source(start) + 1e-6, reel.source(end, before: true)))
    }
    /// 화면을 끌기 시작한 곳에 새 표시를 넣는다. 끄는 동안의 변화까지 한 번에 되돌린다.
    func startSign(at p: CGPoint) {
        guard progress == nil, take == nil, signs.count < Sign.most else { return }
        stopPlaying(); beginEdit()
        let t = time, span = signSpan(signKind, at: t)
        let s = Sign(kind: signKind, start: span.0, end: span.1, ax: p.x, ay: p.y, bx: p.x, by: p.y, at: t, look: Self.lastSign)
        signs = (signs + [s]).sorted { $0.start < $1.start }; pickedSign = s.id
    }
    /// 다 끌었다. 누르기만 한 것처럼 작으면 넣지 않은 것으로 한다.
    func finishSign() {
        if let s = pickedMark, s.tiny { signs.removeAll { $0.id == s.id }; pickedSign = nil }
        endEdit()
    }
    /// 끌지 않고 넣는다. 클릭한 곳이나 포인터가 있던 곳을 가리킨다.
    func insertSign() {
        guard progress == nil, take == nil, signs.count < Sign.most else { return }
        finishWriting(); stopPlaying()
        let p = target(time, time + 1), v = view(reel.joined(time)), w = v.width * 0.13, h = v.height * 0.09
        func x(_ d: Double) -> Double { min(v.maxX - 0.01, max(v.minX + 0.01, d)) }; func y(_ d: Double) -> Double { min(v.maxY - 0.01, max(v.minY + 0.01, d)) }
        let span = signSpan(signKind, at: time)
        var s = Sign(kind: signKind, start: span.0, end: span.1, ax: x(p.x - w), ay: y(p.y - h), bx: x(p.x + w), by: y(p.y + h), at: time, look: Self.lastSign)
        if s.kind == .arrow { let l = p.x - v.minX > v.width * 0.25 ? -1.0 : 1, d = p.y - v.minY < v.height * 0.7 ? 1.0 : -1; s.put(CGPoint(x: x(p.x + l * w * 1.3), y: y(p.y + d * h * 2)), CGPoint(x: x(p.x), y: y(p.y))) }
        edit { signs = (signs + [s]).sorted { $0.start < $1.start } }
        follow(.sign); pickedSign = s.id
    }
    func pickSign(_ id: UUID?) {
        pickedSign = id
        guard let s = pickedMark else { return }
        let j = joined(s), u = reel.joined(time)
        if u < j.start || u >= j.end { stopPlaying(); seek(reel.source(u < j.start ? j.start : max(j.start, j.end - 0.05))) }
    }
    func changeSign(_ change: (inout Sign) -> Void) {
        guard progress == nil, let i = signs.firstIndex(where: { $0.id == pickedSign }) else { return }
        var s = signs[i]; change(&s)
        guard s != signs[i] else { return }
        if before != nil { signs[i] = s } else { edit { signs[i] = s } }
    }
    /// 지금 화면에 보이는 자리에 놓는다. 스크롤로 밀린 만큼은 이 때를 기준으로 다시 센다.
    func placeSign(_ a: CGPoint, _ b: CGPoint) { let t = time; changeSign { $0.put(a, b); $0.at = t } }
    /// 지금 보이는 자리(원본 화면의 0~1).
    func signSpot(_ s: Sign) -> (a: CGPoint, b: CGPoint) {
        let y = s.rides ? ride(s).at(time).y : 0
        return (CGPoint(x: s.ax, y: s.ay + y), CGPoint(x: s.bx, y: s.by + y))
    }
    /// 고른 것이 있으면 그것을 바꾸고, 다음에 넣는 것도 이 종류로 넣는다.
    func setSign(_ k: Sign.Kind) { signKind = k; changeSign { $0.kind = k } }
    func setSign(_ change: (inout Sign.Look) -> Void) {
        changeSign { change(&$0.look) }
        var l = pickedMark?.look ?? Self.lastSign; if pickedMark == nil { change(&l) }
        if l != Self.lastSign { Self.lastSign = l; settings += 1 }
    }
    static var lastSign: Sign.Look {
        get { if let d = defaults?.data(forKey: "signLook"), let l = try? JSONDecoder().decode(Sign.Look.self, from: d) { return l.checked }; return keptSign }
        set { keptSign = newValue; defaults?.set(try? JSONEncoder().encode(newValue), forKey: "signLook") }
    }
    func setRides(_ on: Bool) { let t = time; changeSign { s in let at = signSpot(s); s.put(at.a, at.b); s.at = t; s.rides = on } }
    func removeSign() {
        guard progress == nil, let p = pickedSign else { return }
        edit { signs.removeAll { $0.id == p } }; pickedSign = nil
    }
    /// 시간 줄에서 옮기거나 길이를 바꾼다. d는 이은 때, from은 끌기 시작할 때의 표시.
    func drag(_ from: Sign, _ part: Part, by d: Double) {
        guard let i = signs.firstIndex(where: { $0.id == from.id }) else { return }
        let j = joined(from)
        switch part {
        case .whole: let k = min(reel.total - j.end, max(-j.start, d)); signs[i].start = reel.source(j.start + k); signs[i].end = reel.source(j.end + k, before: true)
        case .start: signs[i].start = reel.source(min(j.end - Sign.shortest, max(0, j.start + d)))
        case .end: signs[i].end = reel.source(max(j.start + Sign.shortest, min(reel.total, j.end + d)), before: true)
        }
    }

    // MARK: 스크롤 따라가기

    /// 살펴본 것을 원본의 때와 자리로 옮겨 하나로 본다.
    private var glideSteps: [Glide.Step] {
        let turn = glideTurn, stock = stock
        if let m = settled.glides, m.turn == turn, m.stock == stock { return m.all }
        var all: [Glide.Step] = []
        for (i, c) in stock.all.enumerated() {
            let by = stock.at[i] - c.start, r = basis.seats[i]
            // 다른 영상으로 넘어가는 곳은 화면이 바뀐 것이다.
            if i > 0 {
                // 사이에 다른 영상을 끼워 넣었다가 이어지는 곳이면, 떠났던 화면으로 돌아온 것이다.
                let left = (0..<i - 1).last { stock.all[$0].file == c.file && abs(stock.all[$0].end - c.start) < 1e-3 }
                all.append(.init(t: stock.at[i], kind: left == nil ? .cut : .back, rect: .unit, from: left.map { stock.at[$0 + 1] }))
            }
            all += basis.pieces[i].glide.steps.filter { $0.t > c.start + 1e-6 && $0.t < c.end }.map { s in
                var s = s; s.t += by; s.dy *= r.height; s.from = s.from.map { $0 + by }
                s.rect = CGRect(x: r.minX + s.rect.minX * r.width, y: r.minY + s.rect.minY * r.height, width: s.rect.width * r.width, height: s.rect.height * r.height); return s
            }
        }
        settled.glides = (turn, stock, all); return all
    }
    func ride(_ s: Sign) -> Ride {
        guard s.rides else { return .still }
        let key = Placed.RideKey(turn: glideTurn, stock: stock, at: s.at, p: s.focus)
        if let m = settled.rides[s.id], m.key == key { return m.ride }
        let r = Ride(glideSteps, at: s.at, p: s.focus); settled.rides[s.id] = (key, r); return r
    }
    /// 따라가지 못하고 제자리에 있는 동안(원본의 때).
    func signLost(_ s: Sign) -> [ClosedRange<Double>] { s.rides ? ride(s).lost(s.start, s.end) : [] }
    /// 표시가 있는 동안에서 아직 살펴보지 않은 곳.
    private var unseen: (piece: Piece, range: ClosedRange<Double>)? {
        for s in signs where s.rides {
            let a = min(s.start, s.at), b = max(s.end, s.at)
            for (i, c) in stock.all.enumerated() {
                let by = c.start - stock.at[i], lo = max(c.start, a + by), hi = min(c.end, b + by), p = basis.pieces[i]
                if hi > lo, let g = p.glide.gaps(lo, hi).first { return (p, g) }
            }
        }
        return nil
    }
    /// 살펴보지 않은 곳이 있으면 뒤에서 읽는다. 한 번 본 곳은 적어 두어 다시 열어도 읽지 않는다.
    func glide() {
        guard gliding == nil, !closed, unseen != nil else { return }
        gliding = 0
        glideWork = Task { [weak self] in
            while let self, !self.closed, !Task.isCancelled {
                // 끄는 동안에는 길이가 계속 바뀐다. 놓은 뒤에 읽는다.
                if self.before != nil { await Moment.pass(60); continue }
                guard let (p, r) = self.unseen else { break }
                let url = p.url, job = Task.detached(priority: .userInitiated) { [weak self] in
                    let told = Told()
                    return await Glide.scan(url, r) { v in if told.passes(v) { Task { @MainActor in if let self, self.gliding != nil { self.gliding = v } } } }
                }
                let found = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { break }
                // 읽지 못한 곳은 움직이지 않은 것으로 보고 다시 읽지 않는다.
                p.glide.add(r, found ?? [])
                if found != nil { MovieNote.setGlide(p.glide, url) }
                self.glideTurn += 1
            }
            self?.gliding = nil; self?.glideWork = nil
        }
    }
    private final class Told: @unchecked Sendable { private var last = 0.0; func passes(_ v: Double) -> Bool { guard v - last > 0.02 else { return false }; last = v; return true } }
    /// 저장하기 전에 다 살펴볼 때까지 기다린다. 따라가지 못한 채로 저장하면 가린 곳이 드러난다.
    func glided() async throws { glide(); while gliding != nil { try Task.checkCancellation(); if glideWork == nil { break }; await Moment.pass(20) } }
}

extension MovieNote {
    static func glide(_ url: URL) -> Glide { Ties.find(url).flatMap { try? Data(contentsOf: $0.glide) }.flatMap { try? JSONDecoder().decode(Glide.self, from: $0) } ?? Glide() }
    static func setGlide(_ g: Glide, _ url: URL) { do { try JSONEncoder().encode(g).write(to: Ties.make(url).glide, options: .atomic) } catch { NSLog("스크롤 기록을 남기지 못했습니다: %@", error.localizedDescription) } }
}
