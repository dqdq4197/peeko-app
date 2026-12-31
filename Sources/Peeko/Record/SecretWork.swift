import AppKit
import SwiftUI

/// 찾고 있는 동안의 모습.
struct Hunt: Equatable {
    /// 읽은 데까지(원본의 때)와 지금까지 찾은 것.
    var read = 0.0, found = Secrets()
    /// 찾기 전에 보던 때와, 읽는 장면을 따라 보여 주고 있으면 그 때.
    var home: Double, trail: Double?
}

/// 영상에서 개인정보를 찾아 가리는 일.
extension MovieModel {
    /// 지금 보이는 것. 찾는 동안에는 찾은 데까지다.
    var shownSecrets: Secrets? { hunt?.found ?? secrets }
    var hasSecrets: Bool { secrets != nil || hunt != nil }

    // MARK: 찾기

    func findSecrets() {
        guard huntWork == nil, progress == nil, take == nil, !closed else { return }
        finishWriting(); stopPlaying(); pickedSign = nil; secretNone = false; secretOver = nil; tour = nil
        follow(.sign); secretOpen = true; huntFailed = false
        hunt = Hunt(home: time, trail: Motion.still ? nil : time)
        // 놓친 곳은 이어서 끌어 덮게 된다.
        signKind = .veil
        let from = stock
        huntWork = Task { [weak self] in
            var made: (Secrets, [Int: String])? = nil, stock = from
            // 찾는 사이에 영상을 이어 붙이거나 뺐으면 처음부터 다시 찾는다.
            while let self, !self.closed, !Task.isCancelled {
                stock = self.stock; made = await self.sweep(stock)
                if stock == self.stock { break }
                self.hunt?.found = Secrets(); self.hunt?.read = 0
            }
            // 끄는 중에 끝났으면 놓을 때까지 기다린다. 한 번의 되돌리기에 섞이면 안 된다.
            while let self, !self.closed, !Task.isCancelled, self.before != nil { await Moment.pass(40) }
            guard let self, !self.closed, !Task.isCancelled else { return }
            self.finishHunt(made)
        }
    }
    private func finishHunt(_ made: (Secrets, [Int: String])?) {
        let back = hunt.flatMap { follows($0) ? $0.home : nil }
        if var all = made?.0, !all.spots.isEmpty {
            all.cover = secrets?.cover ?? .solid
            secretNames = made!.1
            edit { secrets = all }
        } else { secretNone = made != nil; huntFailed = made == nil; if made == nil { HUD.show("영상을 읽지 못했습니다") } }
        hunt = nil; huntWork = nil
        if let back { seek(back) }
        glide()
    }
    /// 이어 붙인 차례대로 모두 읽는다.
    private func sweep(_ stock: Stock) async -> (Secrets, [Int: String])? {
        var whole = Secrets(), book = SecretTrail.Book()
        for (i, c) in stock.all.enumerated() {
            let p = basis.pieces[i], by = stock.at[i] - c.start, seat = basis.seats[i], had = whole, url = p.url, began = book, r = c.start...c.end
            let job = Task.detached(priority: .userInitiated) {
                await SecretScan.run(url, r, book: began) { [weak self] report in await self?.hear(report, p, r, stock, by, had + report.found.placed(by, seat)) }
            }
            let out = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard let out, !Task.isCancelled, !closed else { return nil }
            guard stock == self.stock else { return (whole, [:]) }
            p.glide.add(r, out.steps); MovieNote.setGlide(p.glide, url); glideTurn += 1
            whole = had + out.found.placed(by, seat); book = out.book
        }
        return (whole, book.names)
    }
    /// 장면을 하나 읽었다. 찾은 것을 바로 덮어 보이고, 손을 대지 않았으면 그 장면을 보여 준다.
    private func hear(_ r: SecretScan.Report, _ p: Piece, _ range: ClosedRange<Double>, _ stock: Stock, _ by: Double, _ found: Secrets) async {
        guard var h = hunt, !closed, stock == self.stock else { return }
        let now = Moment.now
        // 빨리 읽히는 영상에서 화면이 번쩍이지 않게, 보이는 것은 천천히 바꾼다.
        guard now - huntShown > 0.12 else { return }
        huntShown = now
        if r.t > range.lowerBound { p.glide.add(range.lowerBound...min(range.upperBound, r.t), r.steps); glideTurn += 1 }
        h.found = found; h.read = r.t + by
        let trails = follows(h)
        h.trail = trails ? min(duration, max(0, h.read)) : nil
        secretNames = r.book.names; hunt = h
        if let t = h.trail { seek(t); hunt?.trail = time }
    }
    /// 아직 읽는 장면을 따라가고 있는지. 다른 것을 만지면 그 자리에 머문다.
    private func follows(_ h: Hunt) -> Bool { h.trail.map { abs($0 - time) < 1e-3 } == true && !playing && before == nil && side == .sign && secretOpen && pickedSign == nil }
    func stopHunt() {
        guard huntWork != nil else { return }
        huntWork?.cancel(); huntWork = nil
        if let h = hunt, follows(h) { seek(h.home) }
        hunt = nil; secretOpen = false
    }
    /// 다 찾을 때까지 기다린다. 찾는 중에 저장하면 가려질 줄 알았던 것이 드러난다.
    /// 끝내 읽지 못했으면 저장하지 않는다.
    func hunted() async throws {
        guard huntWork != nil else { return }
        while huntWork != nil { try Task.checkCancellation(); await Moment.pass(20) }
        if huntFailed { throw CaptureError("영상을 읽지 못해 개인정보를 가리지 못했습니다. 다시 찾은 뒤 저장해 주세요.") }
    }

    // MARK: 고치기

    func openSecrets() { pickedSign = nil; secretNone = false; follow(.sign); secretOpen = true }
    func closeSecrets() { secretOpen = false; secretNone = false; secretOver = nil; tour = nil }
    func changeSecrets(_ change: (inout Secrets) -> Void) {
        guard progress == nil, hunt == nil, var s = secrets else { return }
        change(&s); if s != secrets { edit { secrets = s } }
    }
    func toggleSecret(_ word: Int) { changeSecrets { if $0.bare.remove(word) == nil { $0.bare.insert(word) } }; if secretOver == word { secretOver = nil } }
    /// 켜면 하나씩 뺀 것까지 모두 가린다.
    func setSecrets(_ k: Privacy.Kind, _ on: Bool) {
        changeSecrets { s in
            if on { s.mute.remove(k.rawValue); s.bare.subtract(s.spots.filter { $0.kind == k.rawValue }.map(\.word)) } else { s.mute.insert(k.rawValue) }
        }
    }
    func removeSecrets() { guard progress == nil, secrets != nil else { return }; edit { secrets = nil }; closeSecrets() }

    // MARK: 화면에 놓기

    /// 이은 때로 옮긴 가림막과, 빼 놓은 곳. 잠깐 보이는 것도 버리지 않는다.
    var secretItems: (on: [SignFilm.Item], off: [SignFilm.Item]) {
        guard let s = shownSecrets else { return ([], []) }
        let key = Placed.SignKey(reel: reelTurn, signs: settled.signs, glide: glideTurn, stock: stock)
        if let m = settled.secrets, m.key == key { return (m.on, m.off) }
        let whole = reel.total
        var on: [SignFilm.Item] = [], off: [SignFilm.Item] = []
        for p in s.spots where !s.mute.contains(p.kind) {
            let j = (start: reel.joined(p.start), end: reel.joined(p.end)); guard j.end - j.start > 1e-6 else { continue }
            let i = SignFilm.Item(sign: p.sign(s.cover), ride: p.rides ? path(p.root ?? stock.root(p.at), CGPoint(x: p.rect.midX, y: p.rect.midY), span: p.start...max(p.start, p.end)) : .still, from: j.start, to: j.end >= whole - 0.02 ? .infinity : j.end, word: p.word)
            if s.bare.contains(p.word) { off.append(i) } else { on.append(i) }
        }
        settled.secrets = (key, on, off); return (on, off)
    }
    /// 훑어볼 장면. 자신 없이 읽은 곳이 있으면 앞에 둔다. 잘라 낸 장면은 볼 일이 없다.
    var secretShots: [Secrets.Shot] {
        let all = (shownSecrets?.shots ?? []).filter { s in reel.clips.contains { s.t >= $0.start && s.t < $0.end - 0.02 } }
        return hunt != nil ? all : all.filter(\.doubt) + all.filter { !$0.doubt }
    }
    /// 그 장면에 있던 곳을 한 번씩만 덮은 모습. 화면이 넘어가는 동안 지나온 길까지 덮는 것은 영상에만 있고, 훑어볼 그림에는 없다.
    func secretItems(_ v: Secrets.Shot) -> [SignFilm.Item] {
        guard let s = shownSecrets else { return [] }
        let here = s.spots.filter { $0.rides && $0.start <= v.t && $0.end > v.t && ($0.place < 0 || v.places.contains($0.place)) }
        // 때마다 앞뒤로 조금씩 더 덮어 두어, 막 끝나는 앞의 것이 새것과 겹친다. 같은 글이 여러 줄에 있는 것은 모두 남긴다.
        let rest = Set(here.filter { p in p.place < 0 || !here.contains { $0.place == p.place && $0.at > p.at && p.end <= v.t + 0.03 } }.map(\.id))
        return secretItems.on.filter { rest.contains($0.sign.id) }
    }
    /// 보고 있는 때의 장면.
    var secretShot: Int? { let t = time; return secretShots.firstIndex { abs($0.t - t) < 0.02 } }

    // MARK: 훑어보기

    static let beat = 0.7
    /// 장면을 차례로 넘겨 보인다. 무엇이든 만지면 멈춘다.
    func tourSecrets() {
        if tour != nil { tour = nil; return }
        let all = secretShots; guard !all.isEmpty, progress == nil, take == nil else { return }
        stopPlaying(); tour = 0
        Task { [weak self] in
            for i in all.indices {
                guard let self, !self.closed, self.tour != nil, self.secretShots == all else { break }
                self.seek(all[i].t); self.tour = i
                let at = self.time, until = Moment.now + Self.beat
                while Moment.now < until, !self.closed, self.tour != nil, !self.playing, self.before == nil, abs(self.time - at) < 1e-3, self.secretOpen, self.side == .sign, self.pickedSign == nil { await Moment.pass(20) }
                if Moment.now < until { break }
            }
            self?.tour = nil
        }
    }
}
