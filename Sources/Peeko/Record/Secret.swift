import CoreGraphics
import Foundation

/// 영상에서 찾은 개인정보가 한 번 보이는 동안. 표시의 가림막과 같은 길로 그린다. 무엇이라고 적혀 있었는지는 담지 않는다.
struct Secret: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    /// `Privacy.Kind`의 번호, 같은 글끼리의 번호, 같은 곳끼리의 번호. 화면 끝에 걸려 읽지 못한 줄은 글과 곳이 모두 -1이다.
    var kind: Int, word: Int, place: Int
    var start: Double, end: Double
    /// 자리를 읽은 때와 그때의 자리(원본 화면의 0~1, 왼쪽 위 기준).
    var at: Double, x: Double, y: Double, w: Double, h: Double
    /// at의 장면이 빠졌거나 다른 모양으로 놓였을 때, 자리를 읽은 장면.
    var root: Root?
    /// 스크롤을 따라가는지. 다른 데로 옮겨 가는 동안을 덮는 것은 따라가지 않는다.
    var rides = true
    /// 두 번 읽어 같았는지.
    var sure = true
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    mutating func put(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
    func sign(_ cover: Sign.Cover) -> Sign {
        var l = Sign.Look(); l.cover = cover
        return Sign(id: id, kind: .veil, start: start, end: end, ax: x, ay: y, bx: x + w, by: y + h, at: at, root: root, look: l, rides: rides)
    }
}

/// 영상 하나에서 찾은 개인정보 모두와, 그 가운데 가리지 않기로 한 것.
struct Secrets: Codable, Equatable, Sendable {
    struct Span: Codable, Equatable, Sendable { var start: Double, end: Double }
    /// 훑어볼 장면. doubt면 자신 없이 읽은 곳이 있고, places는 그때 화면에 있던 곳들이다.
    struct Shot: Codable, Equatable, Sendable { var t: Double, doubt = false, places: Set<Int> = [] }
    var cover = Sign.Cover.solid
    var spots: [Secret] = [], shots: [Shot] = []
    /// 가리지 않을 글과 종류의 번호.
    var bare: Set<Int> = [], mute: Set<Int> = []
    /// 찾아본 동안. 나중에 이어 붙인 영상은 아직 찾지 않은 것이다.
    var seen: [Span] = []

    func hides(_ s: Secret) -> Bool { !mute.contains(s.kind) && !bare.contains(s.word) }
    /// 가리는 곳의 수. 같은 자리에 다시 나온 것은 하나로 센다.
    var count: Int { Set(spots.lazy.filter { $0.place >= 0 && hides($0) }.map(\.place)).count }
    /// 그 장면에서 가리는 곳의 수.
    func count(_ s: Shot) -> Int { Set(spots.lazy.filter { s.places.contains($0.place) && hides($0) }.map(\.place)).count }
    var kinds: [Privacy.Kind] { let all = Set(spots.map(\.kind)); return Privacy.Kind.allCases.filter { all.contains($0.rawValue) } }
    func count(_ k: Privacy.Kind, all: Bool = false) -> Int { Set(spots.lazy.filter { $0.kind == k.rawValue && $0.place >= 0 && (all || hides($0)) }.map(\.place)).count }
    /// 하나씩 뺀 글. 종류를 통째로 끈 것은 넣지 않는다.
    var spared: [Secret] {
        var had: Set<Int> = []
        return spots.filter { bare.contains($0.word) && !mute.contains($0.kind) && had.insert($0.word).inserted }
    }
    /// 그 사이에 찾아보지 않은 곳이 있는지.
    func misses(_ duration: Double) -> Bool {
        var at = 0.0
        for s in seen.sorted(by: { $0.start < $1.start }) { if s.start - at > 0.1 { return true }; at = max(at, s.end) }
        return duration - at > 0.1
    }

    func checked(_ duration: Double) -> Secrets? {
        var s = self
        s.spots = spots.filter { p in [p.start, p.end, p.at, p.x, p.y, p.w, p.h].allSatisfy(\.isFinite) && p.start >= -0.01 && p.end <= duration + 0.1 && p.end > p.start && p.w > 0 && p.h > 0 && abs(p.x) < 20 && abs(p.y) < 20 && p.w < 20 && p.h < 20 && Privacy.Kind(rawValue: p.kind) != nil }
        for k in s.spots.indices { s.spots[k].root = s.spots[k].root?.checked }
        s.shots = shots.filter { $0.t.isFinite && $0.t >= 0 && $0.t <= duration + 0.1 }
        s.seen = seen.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
        return s.spots.isEmpty ? nil : s
    }
    /// 원본의 차례가 달라진 만큼 옮긴다. 가림막처럼 나뉜 곳을 모두 덮는다.
    mutating func move(_ s: Shift, from was: Stock) {
        spots = spots.flatMap { g -> [Secret] in
            let at = s.time(g.at)
            return s.all(g.start, g.end).enumerated().map { i, r in
                var n = g; if i > 0 { n.id = UUID() }; n.start = r.0; n.end = r.1; n.at = at ?? r.0
                if at == nil { n.root = g.root ?? was.root(g.at) }
                return n
            }
        }.sorted { $0.start < $1.start }
        shots = shots.compactMap { v in s.time(v.t).map { var v = v; v.t = $0; return v } }.sorted { $0.t < $1.t }
        seen = seen.flatMap { s.all($0.start, $0.end).map { Span(start: $0.0, end: $0.1) } }.sorted { $0.start < $1.start }
    }
    /// 번호는 한 번의 찾기에서 함께 센 것이어야 한다.
    static func + (a: Secrets, b: Secrets) -> Secrets { var a = a; a.spots += b.spots; a.shots += b.shots; a.seen += b.seen; return a }
    /// 파일의 때와 자리로 적힌 것을 원본의 때와 자리로 옮긴다.
    func placed(_ by: Double, _ seat: CGRect) -> Secrets {
        var s = self
        for k in s.spots.indices {
            let q = s.spots[k].rect
            s.spots[k].start += by; s.spots[k].end += by; s.spots[k].at += by
            s.spots[k].put(CGRect(x: seat.minX + q.minX * seat.width, y: seat.minY + q.minY * seat.height, width: q.width * seat.width, height: q.height * seat.height))
        }
        for k in s.shots.indices { s.shots[k].t += by }
        for k in s.seen.indices { s.seen[k].start += by; s.seen[k].end += by }
        return s
    }
}

/// 읽은 장면들을 이어, 찾은 곳이 언제부터 언제까지 어디에 있었는지 정한다. 때는 파일의 때, 자리는 0~1(왼쪽 위 기준).
///
/// 글자를 한두 번 못 읽어도 화면의 그 자리가 그대로면 계속 있는 것으로 본다. 덜 가리는 것보다 조금 더 가리는 쪽을 고른다.
struct SecretTrail {
    struct Found: Sendable { var kind: Privacy.Kind, text: String, rect: CGRect, sure = true }
    /// 여러 영상에서 함께 쓰는 번호. 읽은 글은 찾는 동안에만 들고 있는다.
    struct Book: Sendable {
        var words: [String: Int] = [:], names: [Int: String] = [:]
        fileprivate var places: [(word: Int, x: Double)] = []
        static func key(_ f: Found) -> String {
            let low = f.text.lowercased().filter { !" -.()[]{}/_".contains($0) }
            return "\(f.kind.rawValue)" + low.map { $0 == "o" ? "0" : $0 == "l" || $0 == "i" || $0 == "|" ? "1" : String($0) }.joined()
        }
        mutating func word(_ f: Found) -> Int { let k = Self.key(f); if let w = words[k] { return w }; let w = names.count; words[k] = w; names[w] = f.text; return w }
        /// 스크롤로 오르내린 것은 같은 곳이다. 옆자리에 있는 같은 글은 다른 곳이다.
        mutating func place(_ w: Int, _ x: Double) -> Int {
            if let i = places.firstIndex(where: { $0.word == w && abs($0.x - x) < 0.03 }) { return i }
            places.append((w, x)); return places.count - 1
        }
    }
    private struct Track { var spot: Secret, last: Double, rect: CGRect, sheet: GlideWatch.Sheet, open = true, reads = 1
        /// 글의 일부만 남은 것. 다시 읽히면 새로 센다.
        var part = false
    }
    private struct Look { var t: Double, sheet: GlideWatch.Sheet, places: Set<Int>, doubt: Set<Int>
        /// 다음에 화면이 바뀌기 시작한 때.
        var until: Double?
    }

    let from: Double
    var book: Book
    private var tracks: [Track] = [], looks: [Look] = [], extra: [Secret] = []
    /// 앞서 읽은 화면. 못 읽고 지나간 것이 있는지 거슬러 본다.
    private static let memory = 40

    init(from: Double, book: Book) { self.from = from; self.book = book }

    /// t의 화면에서 찾은 것을 잇는다. stir은 앞서 읽은 뒤 화면이 처음 바뀐 때, touched는 그 자리가 처음 바뀐 때.
    mutating func see(_ t: Double, _ sheet: GlideWatch.Sheet, _ all: [Found], steps: [Glide.Step], stir: Double?, touched: (CGRect) -> Double?) {
        var left = Array(all.indices), here: Set<Int> = [], gone: [(spot: Secret, rect: CGRect)] = []
        let ends = Self.ends(steps, t), since = stir ?? t
        // 여럿이 함께 옆으로 갔으면 제자리에 남은 것은 없다. 비슷한 무늬를 남은 것으로 잘못 보지 않는다.
        let swept = Self.slide(tracks.filter { $0.open && $0.spot.word >= 0 && !$0.part }.compactMap { k -> (CGRect, CGRect)? in
            let (q, s) = Self.move(k.rect, steps, from: k.last, to: t); guard s.y == 0 || s.lost else { return nil }
            return all.first { book.words[Book.key($0)] == k.spot.word && abs($0.rect.midY - q.midY) < q.height }.map { (q, $0.rect) }
        }) != nil
        for i in tracks.indices where tracks[i].open {
            let k = tracks[i], (q, spot) = Self.move(k.rect, steps, from: k.last, to: t)
            tracks[i].spot.end = t
            func sees(_ at: (r: CGRect, spot: Ride.Spot)) -> Bool { (at.spot.pane.map { min(at.r.maxY, $0.upperBound) - max(at.r.minY, $0.lowerBound) } ?? min(at.r.maxY, 1) - max(at.r.minY, 0)) > at.r.height * 0.4 }
            guard sees((q, spot)) else {
                // 화면 밖으로 밀려 나간 것은 다시 들어올 때까지 이어 두되, 화면이 바뀌었으면 끝난 것이다.
                if spot.lost {
                    tracks[i].open = false
                    // 보이던 것이 얼마나 밀렸는지 모르는 채 나갔다. 나가는 동안 지났을 곳을 모두 덮는다.
                    if k.spot.word >= 0, spot.pane != nil, sees(Self.move(k.rect, steps, from: k.last, to: since - 1e-4)) { sweep(k.spot, CGRect(x: k.rect.minX, y: ends.lowerBound, width: k.rect.width, height: ends.upperBound - ends.lowerBound), since, t) }
                }
                continue
            }
            let same = GlideWatch.unlike(k.sheet, k.rect, sheet, q) < 0.3
            // 스크롤되는 곳의 끝에 걸친 것. 머리글에 반쯤 덮이면 읽히지도 앞의 무늬와 맞지도 않지만, 남은 반으로 짐작할 수 있다.
            let edge = !spot.lost && (q.minY < ends.lowerBound + q.height || q.maxY > ends.upperBound - q.height) && steps.contains { $0.kind == .move && $0.t > k.last + 1e-6 && $0.t <= t + 1e-6 }
            if k.spot.word < 0 {
                // 걸려 있던 줄이 다 들어왔으면 이제 글자로 읽힌다.
                if !same || spot.lost || q.minY >= ends.lowerBound && q.maxY <= ends.upperBound { tracks[i].open = false }
                continue
            }
            let near = left.filter { all[$0].kind.rawValue == k.spot.kind && Self.meets(all[$0].rect, q) }
            let hit = k.part ? nil : near.first { n in same || book.words[Book.key(all[n])] == k.spot.word && abs(all[n].rect.minX - q.minX) < 0.012 && abs(all[n].rect.midY - q.midY) < q.height * 0.4 }
            if let hit {
                let f = all[hit]; left.removeAll { $0 == hit }; here.insert(k.spot.place)
                if book.words[Book.key(f)] == nil { book.words[Book.key(f)] = k.spot.word }
                if spot.lost { again(i, f.rect.union(q), t, sheet, since); continue }
                // 글이 길어졌으면 처음 자리도 그만큼 넓힌다.
                let wide = f.rect.offsetBy(dx: k.spot.x - q.minX, dy: k.spot.y - q.minY)
                tracks[i].spot.put(k.spot.rect.union(wide)); tracks[i].reads += 1
                tracks[i].last = t; tracks[i].rect = f.rect.union(q); tracks[i].sheet = sheet
                continue
            }
            if edge, near.isEmpty, !same {
                tracks[i].last = t; tracks[i].rect = q; tracks[i].sheet = sheet; here.insert(k.spot.place)
                continue
            }
            // 그 자리에서 다른 글을 읽었으면 바뀐 것이다. 가려지지 않게 두기로 한 글이 다른 사람의 것까지 드러내면 안 된다.
            let rest = same || near.isEmpty && !swept ? GlideWatch.rest(k.sheet, k.rect, sheet, q) : nil
            if let rest, rest.share >= 0.5 {
                // 포인터가 지나가거나 어두워졌거나 한 번 못 읽었다. 견줄 화면은 읽은 때의 것을 그대로 둔다.
                here.insert(k.spot.place)
                if spot.lost { again(i, q, t, k.sheet.h > 0 ? sheet : k.sheet, since) }
            } else if let rest {
                // 떠오른 창이 일부만 덮었다. 남은 글자만 가린다.
                tracks[i].open = false; here.insert(k.spot.place)
                add(k.spot, CGRect(x: rest.span.lowerBound, y: q.minY, width: rest.span.upperBound - rest.span.lowerBound, height: q.height), t, sheet, from: since, part: true)
            } else { tracks[i].open = false; gone.append((k.spot, q)) }
        }
        // 옆으로 넘기거나 창을 끌면, 읽힌 글이 옮겨 간 만큼 나머지도 함께 갔다. 화면 끝에 잘려 읽히지 않는 것도 그만큼 따라간다.
        var pairs: [(old: Int, new: Int)] = []
        for n in left {
            let f = all[n]
            guard let g = gone.indices.first(where: { g in !pairs.contains { $0.old == g } && (book.words[Book.key(f)] == gone[g].spot.word || Self.same(f, book.names[gone[g].spot.word] ?? "", gone[g].spot, gone[g].rect)) }) else { continue }
            if book.words[Book.key(f)] == nil { book.words[Book.key(f)] = gone[g].spot.word }
            pairs.append((g, n))
        }
        let slid = Self.slide(pairs.map { (gone[$0.old].rect, all[$0.new].rect) })
        for n in left {
            let f = all[n], word = book.word(f), old = pairs.first { $0.new == n }.map { gone[$0.old] }
            // 옮겨 간 것은 앞의 곳과 같은 곳이다.
            let place = old?.spot.place ?? book.place(word, f.rect.midX)
            var s = Secret(kind: f.kind.rawValue, word: word, place: place, start: from, end: t, at: t, x: f.rect.minX, y: f.rect.minY, w: f.rect.width, h: f.rect.height, sure: f.sure)
            s.start = began(f.rect, t, sheet, steps, stir, touched)
            tracks.append(Track(spot: s, last: t, rect: f.rect, sheet: sheet)); here.insert(place)
            if let was = old?.rect ?? slid.map({ f.rect.offsetBy(dx: -$0.dx, dy: -$0.dy) }) { sweep(s, was.union(f.rect), since, t) }
        }
        if let slid {
            for (g, o) in gone.enumerated() where !pairs.contains(where: { $0.old == g }) {
                let r = o.rect.offsetBy(dx: slid.dx, dy: slid.dy)
                sweep(o.spot, o.rect.union(r), since, t)
                if r.maxX > 0.003, r.minX < 0.997, r.maxY > 0, r.minY < 1, Self.inked(sheet, r) { add(o.spot, r, t, sheet, from: since, part: true) }
            }
        }
        for (kind, r) in Self.edges(all, ends) where Self.inked(sheet, r) && !tracks.contains(where: { $0.open && $0.spot.word < 0 && $0.spot.kind == kind.rawValue && Self.meets(Self.move($0.rect, steps, from: $0.last, to: t).0, r) }) {
            var s = Secret(kind: kind.rawValue, word: -1, place: -1, start: from, end: t, at: t, x: r.minX, y: r.minY, w: r.width, h: r.height)
            s.start = began(r, t, sheet, steps, stir, touched); tracks.append(Track(spot: s, last: t, rect: r, sheet: sheet))
        }
        if !looks.isEmpty { looks[looks.count - 1].until = since }
        looks.append(Look(t: t, sheet: sheet, places: here, doubt: Set(tracks.filter { $0.open && !$0.spot.sure && $0.reads < 2 }.map(\.spot.place)).intersection(here)))
        if looks.count > Self.memory { looks[looks.count - 1 - Self.memory].sheet = GlideWatch.Sheet() }
    }
    /// 화면이 바뀌어 스크롤을 더 따라갈 수 없으면, 지금 자리에서 새로 센다.
    private mutating func again(_ i: Int, _ r: CGRect, _ t: Double, _ sheet: GlideWatch.Sheet, _ from: Double) {
        tracks[i].open = false; add(tracks[i].spot, r, t, sheet, from: from, part: tracks[i].part)
    }
    private mutating func add(_ like: Secret, _ r: CGRect, _ t: Double, _ sheet: GlideWatch.Sheet, from: Double, part: Bool) {
        var s = like; s.id = UUID(); s.put(r); s.start = from; s.end = t; s.at = t; s.rides = true
        tracks.append(Track(spot: s, last: t, rect: r, sheet: sheet, part: part))
    }
    /// 옮겨 가는 동안에는 지나온 곳을 모두 덮는다.
    private mutating func sweep(_ like: Secret, _ r: CGRect, _ a: Double, _ b: Double) {
        guard b > a else { return }
        var s = like; s.id = UUID(); s.put(r); s.start = a; s.at = a; s.end = b; s.rides = false; extra.append(s)
    }
    /// 여럿이 함께 옮겨 간 만큼. 저마다 다르게 갔거나 제자리에 있는 것이 더 많으면 없다.
    private static func slide(_ all: [(CGRect, CGRect)]) -> CGVector? {
        let d = all.map { CGVector(dx: $1.minX - $0.minX, dy: $1.midY - $0.midY) }.filter { abs($0.dx) > 0.004 || abs($0.dy) > 0.004 }
        guard !d.isEmpty else { return nil }
        let x = d.map(\.dx).sorted()[d.count / 2], y = d.map(\.dy).sorted()[d.count / 2]
        return d.filter { abs($0.dx - x) < 0.01 && abs($0.dy - y) < 0.01 }.count * 2 > all.count ? CGVector(dx: x, dy: y) : nil
    }
    /// 흐려지거나 반쯤 잘려 조금 다르게 읽힌 같은 글인지. 숫자가 다르면 다른 사람의 것일 수 있어 같다고 보지 않는다.
    private static func same(_ f: Found, _ name: String, _ was: Secret, _ r: CGRect) -> Bool {
        guard f.kind.rawValue == was.kind, abs(f.rect.midY - r.midY) < r.height * 0.6 else { return false }
        var a = Array(f.text.lowercased()); let b = Array(name.lowercased())
        // 화면 끝에 걸려 반쯤 잘린 글자는 다른 글자로 읽힌다.
        if f.rect.minX < 0.004, a.count > 8, !b.reversed().starts(with: a.reversed()) { a.removeFirst() }
        if f.rect.maxX > 0.996, a.count > 8, !b.starts(with: a) { a.removeLast() }
        if a.count >= 8, a.count < b.count, b.starts(with: a) || b.reversed().starts(with: a.reversed()) { return true }
        guard meets(f.rect, r), abs(a.count - b.count) == 1 else { return false }
        let (s, l) = a.count < b.count ? (a, b) : (b, a), n = zip(s, l).prefix { $0 == $1 }.count
        return Array(s[n...]) == Array(l[(n + 1)...]) && !l[n].isNumber
    }
    /// 내용이 잘리는 위와 아래. 스크롤된 적이 있으면 그 자리의 끝이다.
    private static func ends(_ steps: [Glide.Step], _ t: Double) -> ClosedRange<Double> {
        guard let s = steps.last(where: { $0.kind == .move && $0.t <= t + 1e-6 }) else { return 0...1 }
        return max(0, s.rect.minY)...min(1, max(s.rect.minY + 0.01, s.rect.maxY))
    }
    /// 줄이 고르게 놓인 목록에서, 화면 끝에 걸려 반쯤만 보이는 다음 줄. 잘린 글자는 읽히지 않지만 사람은 짐작할 수 있다.
    static func edges(_ all: [Found], _ ends: ClosedRange<Double>) -> [(Privacy.Kind, CGRect)] {
        var out: [(Privacy.Kind, CGRect)] = []
        for (kind, group) in Dictionary(grouping: all, by: \.kind) {
            var left = group.map(\.rect).sorted { $0.minY < $1.minY }
            while let a = left.first {
                let col = left.filter { abs($0.minX - a.minX) < 0.015 }; left.removeAll { abs($0.minX - a.minX) < 0.015 }
                guard col.count > 2 else { continue }
                let gaps = zip(col, col.dropFirst()).map { $1.midY - $0.midY }, d = gaps.sorted()[gaps.count / 2], w = col.map(\.width).max()!, h = col.map(\.height).max()!
                // 빈 줄이 섞여 있어도 되지만, 가장 흔한 간격이 절반은 넘어야 목록이다.
                guard d > h, gaps.filter({ abs($0 - d) < d * 0.12 }).count * 2 >= gaps.count else { continue }
                for y in [col[0].midY - d, col[col.count - 1].midY + d] {
                    let r = CGRect(x: a.minX, y: y - h / 2, width: w, height: h)
                    if r.minY < ends.lowerBound && r.maxY > ends.lowerBound || r.minY < ends.upperBound && r.maxY > ends.upperBound { out.append((kind, r)) }
                }
            }
        }
        return out
    }
    /// 무엇인가 적혀 있는지.
    private static func inked(_ s: GlideWatch.Sheet, _ r: CGRect) -> Bool {
        let v = GlideWatch.cells(r, s.h).map { s.v[$0.y * GlideWatch.cols + $0.x] }
        guard let lo = v.min(), let hi = v.max() else { return false }
        return hi - lo > 12
    }
    /// 새로 찾은 것이 나타난 때.
    private func began(_ r: CGRect, _ t: Double, _ sheet: GlideWatch.Sheet, _ steps: [Glide.Step], _ stir: Double?, _ touched: (CGRect) -> Double?) -> Double {
        var out = t
        for (n, l) in looks.reversed().enumerated() {
            guard l.sheet.h > 0 else { return out }
            let (q, spot) = Self.move(r, steps, from: t, to: l.t), moved = steps.contains { $0.t > l.t + 1e-6 && $0.t <= t + 1e-6 }
            if !spot.lost, min(q.maxY, 1) - max(q.minY, 0) > min(r.height, min(r.maxY, 1) - max(r.minY, 0)) * 0.8, (GlideWatch.rest(l.sheet, q, sheet, r)?.share ?? 0) >= 0.7 { out = l.t; continue }
            // 바로 앞에서 읽은 화면에는 없었다. 그 뒤로 그 자리가 처음 바뀐 때부터다.
            if n == 0 { return max(l.t, (moved ? stir : touched(r) ?? stir) ?? l.t) }
            return l.t
        }
        return from
    }
    /// 스크롤된 만큼 옮긴 자리.
    static func move(_ r: CGRect, _ steps: [Glide.Step], from a: Double, to b: Double) -> (CGRect, Ride.Spot) {
        let lo = min(a, b), hi = max(a, b)
        var n = steps.count; while n > 0, steps[n - 1].t > lo + 1e-6 { n -= 1 }
        let part = steps[n...].prefix { $0.t <= hi + 1e-6 }
        guard !part.isEmpty else { return (r, Ride.Spot()) }
        let s = Ride(Array(part), at: a, p: CGPoint(x: r.midX, y: r.midY)).at(b)
        return (r.offsetBy(dx: 0, dy: s.y), s)
    }
    static func meets(_ a: CGRect, _ b: CGRect) -> Bool { let c = a.intersection(b); return !c.isNull && c.width * c.height > 0.5 * min(a.width * a.height, b.width * b.height) }

    /// 지금까지 찾은 것. to까지 보았다.
    func result(to: Double, done: Bool = false) -> Secrets {
        // 아직 읽는 중이면 지금 보이는 장면까지 덮는다.
        var out = Secrets(); let to = done ? to : to + 0.1
        // 저장하면서 장면의 때가 조금 밀려도 드러나지 않게 앞뒤로 한두 장면씩 더 덮는다.
        out.spots = tracks.map { k in var s = k.spot; s.start = max(from, s.start - 0.04); s.end = k.open ? to : min(to, s.end + 0.02); if k.reads > 1 { s.sure = true }; return s } + extra.map { var s = $0; s.start = max(from, s.start - 0.04); return s }
        out.spots = out.spots.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        let all = looks.map { ($0.t, $0.until ?? (done ? to : nil), $0.places, $0.doubt) }
        out.shots = Self.shots(all).map { v in Self.clean(v, all.last { $0.0 <= v.t + 1e-6 }.map { $0.0...max($0.0, $0.1 ?? $0.0) }, out.spots) }
        out.seen = [.init(start: from, end: to)]
        return out
    }
    /// 화면이 넘어가는 사이에는 앞뒤의 것을 함께 덮는다. 훑어볼 장면은 그 장면이 이어지는 동안에서 가장 깨끗한 때를 고른다.
    static func clean(_ v: Secrets.Shot, _ span: ClosedRange<Double>?, _ spots: [Secret]) -> Secrets.Shot {
        guard let span, span.upperBound > span.lowerBound else { return v }
        let a = span.lowerBound, b = span.upperBound, all = [v.t] + [a + 0.03, a + 0.06, a + 0.1, (a + b) / 2, b - 0.06, b - 0.03].filter { $0 > a && $0 < b }
        // 덮은 것이 적어도, 그 장면에 있어야 할 곳이 빠진 때는 깨끗한 것이 아니다.
        func over(_ t: Double) -> Int { let on = spots.filter { $0.word >= 0 && $0.start <= t && $0.end > t }; return on.count + v.places.subtracting(on.map(\.place)).count * 1000 }
        let least = all.map(over).min()!; var v = v
        v.t = all.first { over($0) == least }!
        return v
    }
    /// 찾은 곳이 모두 한 번은 나오는 가장 적은 장면들. until은 그 장면이 멈춰 있던 때까지다.
    ///
    /// 멈춰 있는 장면에서 먼저 고르고, 넘어가는 동안에만 보인 곳이 있으면 그 장면을 더한다. 멈춘 장면은 바뀐 직후를 피해 조금 뒤를 보여 준다.
    static func shots(_ all: [(t: Double, until: Double?, places: Set<Int>, doubt: Set<Int>)]) -> [Secrets.Shot] {
        var had: Set<Int> = [], out: [Secrets.Shot] = []
        func rests(_ i: Int) -> Bool { (all[i].until ?? all[i].t) - all[i].t >= 0.1 }
        for some in [all.indices.filter(rests), Array(all.indices)] {
            // 처음 나온 것이 사라지기 바로 앞의 장면을 고르면, 그사이 새로 나온 것까지 한 장면에 담긴다.
            for i in some.indices {
                while let j = all[some[i]].places.subtracting(had).map({ p in var j = i; while j + 1 < some.count, all[some[j + 1]].places.contains(p) { j += 1 }; return j }).min() {
                    let k = some[j], l = all[k]
                    out.append(.init(t: rests(k) ? l.t + min(0.1, (l.until! - l.t) / 2) : l.t, doubt: !l.doubt.subtracting(had).isEmpty, places: l.places)); had.formUnion(l.places)
                }
            }
        }
        return out.sorted { $0.t < $1.t }
    }
}
