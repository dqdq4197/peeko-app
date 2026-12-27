import AVFoundation
import AppKit

/// 이어 붙인 목록에서 셈한 것들. 목록이 바뀔 때만 다시 만든다.
struct Basis {
    /// 재생할 줄. bare는 포인터 없는 화면으로 바꾼 것.
    var lanes: [Lane], bare: [Lane]
    var channels: [Int], raw: PointerRaw?, clicks: [ClickSpot], rests: [ClickSpot], rate: Int
    /// 토막마다의 파일과, 화면이 놓인 자리와, 그 소리들이 놓인 줄.
    var pieces: [Piece], seats: [CGRect], maps: [[Int]]
    var footage: Footage?

    @MainActor init(_ stock: Stock, _ main: Piece, _ open: [String: Piece]) {
        let all = stock.all.map { $0.file.flatMap { open[$0] } ?? main }
        pieces = all; rate = all.map(\.rate).max() ?? main.rate
        guard !stock.isPlain else {
            seats = [.unit]; channels = main.channels; maps = [Array(main.channels.indices)]
            lanes = ([main.video] + main.sounds).map { Lane($0, main.seconds) }
            bare = main.raw.map { r in ([r.video] + main.sounds).map { Lane($0, main.seconds) } } ?? lanes
            raw = main.raw; clicks = main.clicks; rests = Self.rests(main.raw, main.seconds)
            return
        }
        let seats = zip(all, stock.all).map { Piece.seat($0.size, in: main.size, fills: $1.fills == true) }
        var channels = main.channels, known: [ObjectIdentifier: [Int]] = [ObjectIdentifier(main): Array(main.channels.indices)], maps: [[Int]] = []
        for p in all {
            if known[ObjectIdentifier(p)] == nil { let l = Piece.lanes(p.channels, onto: channels); channels = l.all; known[ObjectIdentifier(p)] = l.map }
            maps.append(known[ObjectIdentifier(p)]!)
        }
        let at = stock.at, cuts = stock.all
        func film(_ bare: Bool) -> Lane {
            Lane(.video, cuts.indices.map { i in
                let p = all[i], clean = bare ? (p === main ? main.raw : p.bare)?.video : nil
                return .init(track: clean ?? p.video, start: cuts[i].start, length: cuts[i].length, at: at[i], seat: seats[i])
            })
        }
        let sound = channels.indices.map { k in Lane(.audio, cuts.indices.compactMap { i in maps[i].firstIndex(of: k).map { .init(track: all[i].sounds[$0], start: cuts[i].start, length: cuts[i].length, at: at[i]) } }) }
        lanes = [film(false)] + sound; bare = main.raw == nil ? lanes : [film(true)] + sound
        footage = Footage(parts: cuts.indices.map { i in
            .init(film: all[i].url, screen: (all[i] === main ? main.raw : all[i].bare)?.screen, start: cuts[i].start, length: cuts[i].length, at: at[i], seat: seats[i], lanes: maps[i])
        }, size: main.size, sounds: channels.count)
        clicks = cuts.indices.flatMap { i in
            all[i].clicks.filter { $0.t >= cuts[i].start && $0.t < cuts[i].end }.map { c in
                ClickSpot(t: c.t - cuts[i].start + at[i], x: seats[i].minX + c.x * seats[i].width, y: seats[i].minY + c.y * seats[i].height)
            }.filter { (0...1).contains($0.x) && (0...1).contains($0.y) }
        }
        raw = main.raw.map { Self.merge($0, main, all, cuts, at, seats) }
        rests = Self.rests(raw, stock.duration)
        self.seats = seats; self.channels = channels; self.maps = maps
    }
    private static func rests(_ r: PointerRaw?, _ duration: Double) -> [ClickSpot] { r.map { Pan.rests($0.track.spots.map { ($0.t, $0.x, $0.y) }, duration: duration) } ?? [] }

    /// 토막마다의 포인터를 원본의 때와 자리로 옮겨 하나로 잇는다. 포인터가 화면에 찍힌 영상이 나오는 동안에는 화면 밖에 둔다.
    private static func merge(_ own: PointerRaw, _ main: Piece, _ all: [Piece], _ cuts: [Splice], _ at: [Double], _ seats: [CGRect]) -> PointerRaw {
        var out = PointerTrack(width: own.track.width, height: own.track.height), images: [CGImage?] = [], bases: [String: Int] = [:]
        out.look = own.track.look; out.walls = Array(at.dropFirst().dropLast())
        for i in cuts.indices {
            let p = all[i], c = cuts[i], r = seats[i], to = at[i]
            guard let from = p === main ? own : p.bare else { out.spots.append(.init(t: to, x: -10, y: -10, shape: 0)); continue }
            let key = "\(ObjectIdentifier(p)) \(r)"
            if bases[key] == nil {
                bases[key] = images.count; images += from.images
                // 작게 놓은 화면에서는 포인터도 그만큼 작다.
                let k = r.width * own.track.width / from.track.width
                out.shapes += from.track.shapes.map { s in var s = s; s.width *= k; s.height *= k; s.hotX *= k; s.hotY *= k; return s }
            }
            let base = bases[key]!
            func put(_ s: PointerTrack.Spot, _ t: Double) { out.spots.append(.init(t: t - c.start + to, x: r.minX + s.x * r.width, y: r.minY + s.y * r.height, shape: s.shape + base)) }
            if let s = from.track.spot(c.start) { put(s, c.start) }
            for s in from.track.spots where s.t > c.start && s.t < c.end { put(s, s.t) }
            out.presses += from.track.presses.filter { $0.t >= c.start && $0.t < c.end }.map { s in
                var s = s; s.t += to - c.start; s.end = s.end.map { min($0, c.end) + to - c.start }; s.x = r.minX + s.x * r.width; s.y = r.minY + s.y * r.height; return s
            }
        }
        return PointerRaw(screen: own.screen, asset: own.asset, video: own.video, track: out, images: images, hold: own.hold, face: own.face)
    }
}

extension MovieModel {
    var duration: Double { stock.duration }
    /// 녹화하면서 누른 곳. 다른 앱의 동영상에는 없다.
    var clicks: [ClickSpot] { basis.clicks }
    /// 누르지 않은 녹화에서 포인터가 머문 곳.
    var rests: [ClickSpot] { basis.rests }
    var raw: PointerRaw? { basis.raw }
    var sounds: [String] { Self.names(basis.channels) }
    var hasSound: Bool { !basis.channels.isEmpty }
    /// 말소리만 녹음한 소리의 번호.
    var voice: Int? { basis.channels == [2, 1] ? 1 : basis.channels == [1] ? 0 : nil }
    var sourceRate: Int { basis.rate }

    /// 이은 때에서 토막이 보이는 동안.
    private func shown(_ i: Int) -> ClosedRange<Double>? {
        let r = stock.range(i), a = reel.joined(r.lowerBound), b = reel.joined(r.upperBound)
        return b > a + 1e-6 ? a...b : nil
    }
    /// 화면이 틀보다 작아 배경이 드러나는 동안.
    var holes: Holes {
        guard !stock.isPlain else { return Holes() }
        return Holes(all: stock.all.indices.compactMap { i in
            let s = basis.seats[i]
            guard s.minX > 0.0005 || s.minY > 0.0005 else { return nil }
            return shown(i).map { .init(from: $0.lowerBound, to: $0.upperBound, rect: s) }
        }, end: reel.total)
    }
    /// 이어 붙인 영상이라 찍은 얼굴이 없는 동안.
    var away: [ClosedRange<Double>] { stock.isPlain ? [] : stock.all.indices.filter { stock.all[$0].file != nil }.compactMap(shown) }
    var ownBits: [FaceFilm.Bit] { stock.all.indices.filter { stock.all[$0].file == nil }.map { .init(start: stock.all[$0].start, length: stock.all[$0].length, at: stock.at[$0]) } }

    // MARK: 살펴보기

    /// 지금 쓰는 파일들. 같은 것은 한 번만.
    var used: [Piece] { basis.pieces.reduce(into: []) { out, p in if !out.contains(where: { $0 === p }) { out.append(p) } } }
    /// 파일마다 살펴본 것을 원본의 때로 옮겨 하나로 본다.
    var mergedCalm: CalmMap? {
        guard !stock.isPlain else { return main.calm }
        var out = CalmMap(); out.voices = Array(repeating: [], count: basis.channels.count)
        for (i, c) in stock.all.enumerated() {
            guard let m = basis.pieces[i].calm else { continue }
            let by = stock.at[i] - c.start
            func inside(_ t: [Double]) -> [Double] { t.filter { $0 >= c.start && $0 < c.end }.map { $0 + by } }
            out.pictures += m.pictures.compactMap { p in let a = max(p.start, c.start), b = min(p.end, c.end); return b - a >= CalmMap.least ? Calm(start: a + by, end: b + by) : nil }
            out.moves += inside(m.moves)
            for (k, v) in m.voices.enumerated() where k < basis.maps[i].count { out.voices[basis.maps[i][k]] += inside(v) }
        }
        return out
    }
    var mergedTalk: [Calm] {
        guard let voice else { return [] }
        return stock.all.enumerated().flatMap { i, c -> [Calm] in
            guard let k = basis.maps[i].firstIndex(of: voice) else { return [] }
            return (basis.pieces[i].talk[k] ?? []).compactMap { t in let a = max(t.start, c.start), b = min(t.end, c.end); return b > a ? Calm(start: a + stock.at[i] - c.start, end: b + stock.at[i] - c.start) : nil }
        }
    }

    // MARK: 작은 그림

    /// 원본의 때가 어느 파일의 언제인지.
    func place(of t: Double) -> (piece: Piece, time: Double, whole: Bool) {
        let i = stock.index(at: t)
        return (basis.pieces[i], min(stock.all[i].end, stock.all[i].start + t - stock.at[i]), basis.seats[i] == .unit)
    }
}
