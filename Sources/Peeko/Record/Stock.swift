import AVFoundation
import AppKit

/// 이어 붙인 영상 한 토막. 때는 그 파일에서 잰다.
struct Splice: Codable, Equatable, Identifiable {
    var id = UUID()
    /// 이어 붙인 파일의 이름(`Joined`에 있다). 열어 놓은 영상 자신이면 nil.
    var file: String?
    /// 보여 줄 이름.
    var name: String?
    var start: Double, end: Double
    /// 화면의 모양이 다를 때 잘라서 꽉 채울지. 아니면 모두 보이게 놓는다.
    var fills: Bool?
    var length: Double { end - start }
}

/// 편집하는 '원본'. 파일 하나이거나, 여러 파일을 차례로 이은 것이다.
///
/// 조각과 줌, 글, 자막은 모두 이 원본의 때로 적는다. 그래서 여러 영상을 이어도 나머지는 하나의 긴 영상을 다룰 때와 똑같다.
/// 끼워 넣거나 순서를 바꾸면 원본의 때가 달라지므로, 그때마다 `Shift`를 함께 돌려주어 적어 둔 때를 모두 옮긴다.
struct Stock: Equatable {
    /// 열어 놓은 영상의 길이.
    let own: Double
    private(set) var all: [Splice]
    /// at[i]는 i번째 토막이 시작하는 때. 끝에 전체 길이가 하나 더 있다.
    private(set) var at: [Double]

    init(own: Double, _ saved: [Splice]? = nil) {
        self.own = own; all = saved.flatMap { Self.sound($0, own) ? $0 : nil } ?? [Splice(start: 0, end: own)]; at = Self.places(all)
    }
    private init(own: Double, laid: [Splice]) { self.own = own; all = Self.neat(laid); at = Self.places(all) }
    /// 손상된 값은 쓰지 않는다.
    static func sound(_ s: [Splice], _ own: Double) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.length > 0 && $0.length < 86_400 && ($0.file.map(Joined.valid) ?? ($0.end <= own + 0.01)) }
    }
    static func length(_ s: [Splice]?, _ own: Double) -> Double { s.flatMap { sound($0, own) ? $0.reduce(0) { $0 + $1.length } : nil } ?? own }
    private static func places(_ s: [Splice]) -> [Double] { s.reduce(into: [0.0]) { $0.append($0[$0.count - 1] + $1.length) } }
    /// 이어지는 토막은 하나로 본다. 끼웠던 것을 빼거나 순서를 되돌리면 처음 모습이 된다.
    private static func neat(_ s: [Splice]) -> [Splice] {
        s.filter { $0.length > 1e-6 }.reduce(into: []) { out, p in
            if let l = out.last, l.file == p.file, l.fills == p.fills, abs(l.end - p.start) < 1e-6 { out[out.count - 1].end = p.end } else { out.append(p) }
        }
    }

    var duration: Double { at[all.count] }
    /// 아무것도 이어 붙이지 않았는지.
    var isPlain: Bool { all.count == 1 && all[0].file == nil && all[0].start < 1e-6 && abs(all[0].end - own) < 1e-6 }
    var files: Set<String> { Set(all.compactMap(\.file)) }
    /// 두 토막이 만나는 때.
    var edges: [Double] { Array(at.dropFirst().dropLast()) }
    /// 그때의 토막. 만나는 때는 뒤 토막이다.
    func index(at t: Double) -> Int { all.indices.last { at[$0] <= t + 1e-6 } ?? 0 }
    func range(_ i: Int) -> ClosedRange<Double> { at[i]...at[i + 1] }
    /// 그때의 장면이 어느 파일의 언제인지.
    func root(_ t: Double) -> Root { let i = index(at: t), c = all[i]; return Root(file: c.file, t: min(c.end, c.start + max(0, t - at[i])), fills: c.fills == true) }
    /// i번째 토막이 같은 파일을 같은 모양으로 보여 주는지.
    func shows(_ i: Int, _ r: Root) -> Bool { all[i].file == r.file && (all[i].fills == true) == r.fills }

    // MARK: 고치기

    /// 원본의 때 t에 끼워 넣는다.
    func adding(_ s: Splice, at t: Double) -> (Stock, Shift) {
        let t = min(duration, max(0, t)), d = s.length
        return (Stock(own: own, laid: cut(0, t) + [s] + cut(t, duration)), Shift([(0, t, 0), (t, duration, t + d)]))
    }
    func removing(_ i: Int) -> (Stock, Shift) {
        let r = range(i)
        return (Stock(own: own, laid: Array(all[..<i] + all[(i + 1)...])), Shift([(0, r.lowerBound, 0), (r.upperBound, duration, r.lowerBound)]))
    }
    /// 나눈 구간들을 새 차례로 늘어놓는다. 구간들은 빈틈없이 전체를 덮어야 한다.
    func ordering(_ blocks: [ClosedRange<Double>]) -> (Stock, Shift) {
        var u = 0.0, parts: [(from: Double, to: Double, at: Double)] = []
        for b in blocks { parts.append((b.lowerBound, b.upperBound, u)); u += b.upperBound - b.lowerBound }
        return (Stock(own: own, laid: blocks.flatMap { cut($0.lowerBound, $0.upperBound) }), Shift(parts.sorted { $0.from < $1.from }))
    }
    func filling(_ i: Int, _ on: Bool) -> Stock { var s = all; s[i].fills = on ? true : nil; return Stock(own: own, laid: s) }
    /// a부터 b까지에 든 토막들.
    private func cut(_ a: Double, _ b: Double) -> [Splice] {
        all.indices.compactMap { i in
            let lo = max(a, at[i]), hi = min(b, at[i + 1])
            guard hi - lo > 1e-6 else { return nil }
            var s = all[i]
            if lo > at[i] + 1e-9 { s.start = all[i].start + lo - at[i]; s.id = UUID() }
            if hi < at[i + 1] - 1e-9 { s.end = all[i].start + hi - at[i] }
            return s
        }
    }
}

/// 표시의 자리를 정한 장면. 원본의 때는 순서를 바꾸면 달라지고 그 장면을 빼면 사라지지만, 파일의 때는 그대로다.
struct Root: Codable, Equatable, Sendable {
    var file: String?
    var t: Double
    var fills = false
    var checked: Root? { t.isFinite && file.map(Joined.valid) != false ? self : nil }
}

/// 원본의 차례가 달라졌을 때 옛 때를 새 때로 옮기는 법.
struct Shift: Equatable {
    struct Part: Equatable { var from: Double, to: Double, at: Double }
    let parts: [Part]
    init(_ p: [(from: Double, to: Double, at: Double)]) { parts = p.filter { $0.to - $0.from > 1e-9 }.map { Part(from: $0.from, to: $0.to, at: $0.at) } }
    /// 구간이 만나는 때는 뒤 구간을 따라가고, before면 앞 구간을 따라간다. 빠진 구간이면 nil.
    private func part(_ t: Double, before: Bool = false) -> Part? {
        before ? parts.first { t > $0.from + 1e-9 && t <= $0.to + 1e-6 } ?? parts.first { abs(t - $0.from) < 1e-6 }
               : parts.last { t >= $0.from - 1e-9 && t < $0.to - 1e-9 } ?? parts.first { abs(t - $0.to) < 1e-6 }
    }
    func time(_ t: Double, before: Bool = false) -> Double? { part(t, before: before).map { $0.at + t - $0.from } }
    /// 걸친 구간마다 옮긴 때. 이어지는 것은 하나로 잇는다.
    func all(_ a: Double, _ b: Double) -> [(Double, Double)] {
        parts.compactMap { p in let lo = max(a, p.from), hi = min(b, p.to); return hi > lo + 1e-6 ? (p.at + lo - p.from, p.at + hi - p.from) : nil }.sorted { $0.0 < $1.0 }
            .reduce(into: []) { out, r in if let l = out.last, r.0 - l.1 < 1e-6 { out[out.count - 1].1 = r.1 } else { out.append(r) } }
    }
    /// 가장 많이 걸친 구간을 따라간다. 그 구간 밖으로 걸친 앞뒤는 잘린다.
    func span(_ a: Double, _ b: Double) -> (start: Double, end: Double, by: Double)? {
        var best: (Part, Double)?
        for p in parts { let n = min(b, p.to) - max(a, p.from); if n > (best?.1 ?? 0) + 1e-6 { best = (p, n) } }
        return best.map { p, _ in (p.at + max(a, p.from) - p.from, p.at + min(b, p.to) - p.from, p.at - p.from) }
    }
}

extension MovieNote.Work {
    /// 원본의 차례가 달라진 만큼 적어 둔 때를 모두 옮긴다. 배경 음악은 이은 때로 놓여 있어 그대로다.
    /// was는 옮기기 전의 차례.
    mutating func move(_ s: Shift, from was: Stock) {
        clips = clips?.compactMap { c in s.span(c.start, c.end).map { var c = c; c.start = $0.start; c.end = $0.end; return c } }.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        zooms = zooms.compactMap { z in
            guard let r = s.span(z.start, z.end), r.end - r.start >= 0.3 else { return nil }
            var z = z; z.start = r.start; z.end = r.end
            for i in z.stops.indices { z.stops[i].t += r.by; z.stops[i].way = nil }
            // 앞이 잘렸으면 그때 보고 있던 곳에서 시작한다.
            var first = z.stops.last { $0.t <= r.start } ?? z.stops[0]; first.t = max(first.t, r.start)
            z.stops = [first] + z.stops.filter { $0.t > first.t && $0.t <= r.end }
            return z
        }.sorted { $0.start < $1.start }
        notes = notes?.compactMap { n in s.span(n.start, n.end).flatMap { r in r.end - r.start < 0.3 ? nil : { var n = n; n.start = r.start; n.end = r.end; return n }() } }.sorted { $0.start < $1.start }
        signs = signs?.flatMap { g -> [Sign] in
            let at = s.time(g.at)
            // 가림막은 나뉜 곳을 모두 덮어야 한다. 한쪽만 따라가면 다른 쪽에서 가린 것이 드러난다.
            let all = g.kind == .veil ? s.all(g.start, g.end) : s.span(g.start, g.end).map { [($0.start, $0.end)] } ?? []
            return all.filter { g.kind == .veil || $0.1 - $0.0 >= 0.3 }.enumerated().map { i, r in
                var n = g; if i > 0 { n.id = UUID() }; n.start = r.0; n.end = r.1; n.at = at ?? r.0
                if at == nil { n.root = g.root ?? was.root(g.at) }
                return n
            }
        }.sorted { $0.start < $1.start }
        secrets?.move(s, from: was); if secrets?.spots.isEmpty == true { secrets = nil }
        if let spans = face?.spans { face?.spans = spans.compactMap { f in s.span(f.start, f.end).flatMap { r in r.end - r.start < 0.3 ? nil : { var f = f; f.start = r.start; f.end = r.end; return f }() } }.sorted { $0.start < $1.start } }
        if let hands = pan?.hands { pan?.hands = hands.compactMap { h in s.time(h.t).map { var h = h; h.t = $0; return h } }.sorted { $0.t < $1.t } }
        if let t = pan?.spot?.t { pan?.spot?.t = s.time(t) ?? 0 }
        effects = effects?.compactMap { e in s.time(e.at).map { var e = e; e.at = $0; return e } }
        says = says?.compactMap { v in s.time(v.at).map { var v = v; v.at = $0; return v } }
        // 입힌 목소리의 자막은 그 소리의 때로 적혀 있다.
        captions = captions?.flatMap { c -> [Caption] in
            guard c.file == nil else { return [c] }
            // 줄의 가운데에서 나뉘었으면 뒷말은 새 줄이 되어 제 장면을 따라간다.
            var lines: [(by: Double, words: [Caption.Word])] = []
            for w in c.words {
                guard let r = s.span(w.start, w.end) else { continue }
                var w = w; w.start = r.start; w.end = max(r.start, r.end)
                if let l = lines.last, abs(l.by - r.by) < 1e-6 { lines[lines.count - 1].words.append(w) } else { lines.append((r.by, [w])) }
            }
            return lines.enumerated().map { i, l in var c = c; if i > 0 { c.id = UUID() }; c.words = l.words; return c }
        }
    }
    /// i번째 토막의 화면이 a에서 b로 옮겨 놓일 때, 그 위에 놓은 표시와 찾은 곳도 함께 옮긴다. was는 바꾸기 전의 차례.
    mutating func refill(_ i: Int, _ was: Stock, from a: CGRect, to b: CGRect) {
        let r = was.range(i), on = was.all[i].fills != true
        func put(_ p: CGPoint) -> CGPoint { CGPoint(x: b.minX + (p.x - a.minX) / a.width * b.width, y: b.minY + (p.y - a.minY) / a.height * b.height) }
        signs = signs?.flatMap { g -> [Sign] in
            let home = g.root ?? was.root(g.at), lo = max(g.start, r.lowerBound), hi = min(g.end, r.upperBound)
            guard was.shows(i, home) else { return [g] }
            var stay = g, gone = g
            stay.root = home; gone.put(put(g.a), put(g.b)); gone.root = Root(file: home.file, t: home.t, fills: on)
            guard hi > lo + 1e-6 else { return [stay] }
            // 같은 파일의 다른 토막에도 걸쳐 있으면, 옮겨 놓이는 데만 나눈다.
            guard was.all.indices.contains(where: { $0 != i && was.shows($0, home) && min(g.end, was.at[$0 + 1]) > max(g.start, was.at[$0]) + 1e-6 }) else { return [gone] }
            guard g.kind == .veil else { return [(hi - lo) * 2 >= g.length ? gone : stay] }
            return [(stay, g.start, lo), (gone, lo, hi), (stay, hi, g.end)].filter { $0.2 - $0.1 > 1e-6 }.enumerated().map { n, p in var s = p.0; if n > 0 { s.id = UUID() }; s.start = p.1; s.end = p.2; return s }
        }.sorted { $0.start < $1.start }
        guard var all = secrets else { return }
        for k in all.spots.indices {
            let g = all.spots[k], home = g.root ?? was.root(g.at)
            guard was.shows(i, home) else { continue }
            all.spots[k].root = home
            guard was.index(at: g.start) == i else { continue }
            let p = put(g.rect.origin), q = put(CGPoint(x: g.rect.maxX, y: g.rect.maxY))
            all.spots[k].put(CGRect(x: p.x, y: p.y, width: q.x - p.x, height: q.y - p.y)); all.spots[k].root = Root(file: home.file, t: home.t, fills: on)
        }
        secrets = all
    }
}

/// 이어 붙인 영상을 두는 곳. 가져온 파일을 지우거나 옮겨도 편집이 깨지지 않게 한 벌을 둔다. 같은 디스크에서는 복제라 자리를 더 쓰지 않는다.
enum Joined {
    static var folder: URL = Library.home.appendingPathComponent("joined", isDirectory: true)
    static let kinds = ["mov", "mp4", "m4v"]
    static func valid(_ n: String) -> Bool {
        let p = n.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 2 && p[0].count == 32 && p[0].allSatisfy { "0123456789abcdef".contains($0) } && kinds.contains(String(p[1]))
    }
    static func url(_ n: String) -> URL { folder.appendingPathComponent(n) }
    static func canAdd(_ u: URL) -> Bool { kinds.contains(u.pathExtension.lowercased()) }
    static func touch(_ n: String) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(n).path) }

    static func add(_ from: URL) throws -> String {
        let fm = FileManager.default
        guard canAdd(from) else { throw CaptureError(L("동영상 파일만 이어 붙일 수 있습니다.")) }
        guard let print = Ties.print(from) else { throw CaptureError(L("파일을 읽을 수 없습니다.")) }
        let name = print + "." + from.pathExtension.lowercased(), to = url(name)
        guard valid(name) else { throw CaptureError(L("쓸 수 없는 파일입니다.")) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: to.path) {
            let size = ((try? fm.attributesOfItem(atPath: from.path))?[.size] as? Int64) ?? 0
            let part = folder.appendingPathComponent(UUID().uuidString + ".part")
            if clonefile(from.path, part.path, 0) != 0 {
                if let free = DiskRoom.free(at: to), free < size + 200_000_000 { throw CaptureError(L("저장 공간이 모자랍니다. \(DiskRoom.text(size))가 필요합니다.")) }
                try fm.copyItem(at: from, to: part)
            }
            do { try fm.moveItem(at: part, to: to) } catch { try? fm.removeItem(at: part); throw error }
            // 누른 곳과 포인터 없는 화면도 이어 둔다. 가져온 녹화를 지워도 남는다.
            // 이어 붙인 것은 합쳐진 영상으로 쓰므로 완성본의 편집은 떼어 둔다.
            if Ties.find(from) != nil, let t = try? Ties.make(to), t.card.from != nil { try? Ties.change(t) { $0.from = nil }; for f in [t.made, t.next] { try? fm.removeItem(at: f) } }
        }
        touch(name)
        return name
    }
    /// 어느 영상에도 이어 붙어 있지 않은 것을 지운다. 방금 뺀 것은 되돌릴 수 있게 하루가 지난 것만 본다.
    static func tidy(now: Date = Date()) {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let used = Set(Ties.all().flatMap(MovieNote.joined))
        for f in all where (valid(f.lastPathComponent) || f.pathExtension == "part") && !used.contains(f.lastPathComponent) {
            guard let t = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(t) > 86_400 else { continue }
            let gone = f.pathExtension == "part" ? [] : Ties.leaving([f])
            try? fm.removeItem(at: f); for g in gone { try? fm.removeItem(at: g) }
        }
    }
}

/// 읽어 둔 파일 하나. 이어 붙인 것과 열어 놓은 것이 같은 모양이다.
final class Piece: @unchecked Sendable {
    let url: URL, asset: AVURLAsset, video: AVAssetTrack, sounds: [AVAssetTrack], channels: [Int]
    /// 바로 세워 본 크기와 길이.
    let size: CGSize, seconds: Double, rate: Int, least: Double
    let raw: PointerRaw?, clicks: [ClickSpot]
    /// 화면과 소리를 살펴본 결과. 한 번만 살펴본다.
    @MainActor var calm: CalmMap?, glide: Glide, talk: [Int: [Calm]] = [:], swells: [Int: Swell] = [:], looked = false

    private init(_ url: URL, _ asset: AVURLAsset, _ video: AVAssetTrack, _ sounds: [AVAssetTrack], _ channels: [Int], _ size: CGSize, _ seconds: Double, _ rate: Int, _ least: Double, _ raw: PointerRaw?) {
        self.url = url; self.asset = asset; self.video = video; self.sounds = sounds; self.channels = channels; self.size = size; self.seconds = seconds; self.rate = rate; self.least = least
        self.raw = raw; clicks = MovieNote.clicks(url); glide = MovieNote.glide(url)
    }
    /// 이어 붙일 파일은 화면이 있는 데까지만 쓴다. 소리만 남은 끝이 다음 영상 앞에서 검게 보이지 않는다.
    static func load(_ url: URL, joined: Bool = false) async -> Piece? {
        let asset = AVURLAsset(url: url)
        guard let whole = try? await asset.load(.duration).seconds, whole.isFinite, whole > 0, let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform, range) = try? await track.load(.naturalSize, .preferredTransform, .timeRange), let least = try? await track.load(.minFrameDuration).seconds else { return nil }
        let sounds = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        for t in sounds { _ = try? await t.load(.timeRange, .preferredTransform) }
        let r = CGRect(origin: .zero, size: natural).applying(transform), size = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
        var channels: [Int] = []
        for t in sounds { channels.append(((try? await t.load(.formatDescriptions))?.first?.audioStreamBasicDescription).map { Int($0.mChannelsPerFrame) } ?? 0) }
        let seconds = joined && range.end.seconds > 0.1 ? min(whole, range.end.seconds) : whole
        guard size.width > 0, size.height > 0, !joined || seconds > 0.1 else { return nil }
        return Piece(url, asset, track, sounds, channels, size, seconds, await Pace.measure(track), least, await PointerRaw.load(url))
    }
    /// 포인터 없는 화면으로 바꿔 쓸 수 있는지. 얼굴까지 찍힌 것은 얼굴이 사라지므로 녹화한 그대로 쓴다.
    var bare: PointerRaw? { raw?.face == nil ? raw : nil }

    /// 크기가 다른 화면을 frame에 놓은 자리(0~1, 왼쪽 위 기준). 채우면 밖으로 넘친다.
    static func seat(_ size: CGSize, in frame: CGSize, fills: Bool) -> CGRect {
        guard size != frame else { return .unit }
        let a = frame.width / size.width, b = frame.height / size.height, k = fills ? max(a, b) : min(a, b), w = size.width * k / frame.width, h = size.height * k / frame.height
        // 한두 화소 다른 것은 같은 모양으로 본다. 가는 틈이 보이지 않는다.
        if abs(w - 1) * frame.width < 3, abs(h - 1) * frame.height < 3 { return .unit }
        return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }
    /// 녹화한 소리들을 이미 있는 줄에 나눠 놓는다. 마이크는 마이크끼리, 컴퓨터 소리는 컴퓨터 소리끼리 있어야 크기를 함께 바꿀 수 있다.
    static func lanes(_ channels: [Int], onto have: [Int]) -> (map: [Int], all: [Int]) {
        var all = have, free = Set(have.indices), map: [Int] = []
        for c in channels {
            if let i = free.sorted().first(where: { have[$0] == c }) ?? free.min() { map.append(i); free.remove(i) } else { all.append(c); map.append(all.count - 1) }
        }
        return (map, all)
    }
}

/// 재생하고 저장할 원본을 이루는 줄. 화면 하나와 소리 여럿이 저마다 어느 파일의 어디를 언제 보여 주는지 적는다.
struct Lane {
    struct Bit {
        var track: AVAssetTrack
        /// 파일의 때 start부터 length만큼을 원본의 때 at에 둔다.
        var start: Double, length: Double, at: Double
        var seat = CGRect.unit
    }
    var type: AVMediaType, bits: [Bit]
    init(_ t: AVAssetTrack, _ length: Double) { type = t.mediaType; bits = [Bit(track: t, start: 0, length: length, at: 0)] }
    init(_ type: AVMediaType, _ bits: [Bit]) { self.type = type; self.bits = bits }
    /// 크기나 방향이 저마다 달라 하나씩 맞춰 놓아야 하는지.
    var mixed: Bool { guard type == .video, bits.count > 1 else { return false }; let a = bits[0].track; return bits.contains { $0.seat != .unit || $0.track.naturalSize != a.naturalSize || $0.track.preferredTransform != a.preferredTransform } }
}

/// 화면이 틀보다 작아 배경이 드러나는 동안과 그 화면이 놓인 자리. 때는 이은 때, 자리는 0~1.
struct Holes: Sendable, Equatable {
    struct One: Sendable, Equatable { var from: Double, to: Double, rect: CGRect }
    var all: [One] = []
    /// 이은 영상의 끝. 맨 끝의 때는 마지막 화면에 든 것으로 본다.
    var end = 0.0
    /// view만큼 보일 때 그 안에서 화면이 차지하는 자리. 다 차면 nil.
    func at(_ u: Double, view: CGRect) -> CGRect? {
        guard let h = all.last(where: { u >= $0.from - 1e-6 && u < $0.to - 1e-6 }) ?? all.last(where: { u >= $0.to - 1e-6 && $0.to >= end - 1e-6 }) else { return nil }
        let r = view.part(h.rect).intersection(.unit)
        return r.isNull || r.minX < 0.0005 && r.minY < 0.0005 && r.maxX > 0.9995 && r.maxY > 0.9995 ? nil : r
    }
}

/// 다른 스레드에서 파일을 새로 읽어 같은 원본을 만드는 법. 저장과 어림, GIF가 쓴다.
struct Footage: Sendable, Equatable {
    struct Part: Sendable, Equatable { var film: URL, screen: URL?, start: Double, length: Double, at: Double, seat: CGRect, lanes: [Int] }
    var parts: [Part], size: CGSize, sounds: Int
    var duration: Double { parts.last.map { $0.at + $0.length } ?? 0 }
    var screens: Bool = false

    /// 트랙은 제 파일을 붙잡지 않는다. 다 이을 때까지 파일(keep)을 함께 들고 있어야 한다.
    func lanes() async throws -> (all: [Lane], keep: [AVURLAsset]) {
        var open: [URL: (AVURLAsset, AVAssetTrack?, [AVAssetTrack])] = [:]
        for u in Set(parts.flatMap { [$0.film, $0.screen].compactMap { $0 } }) {
            let a = AVURLAsset(url: u), v = try await a.loadTracks(withMediaType: .video).first, s = try await a.loadTracks(withMediaType: .audio)
            _ = try await v?.load(.timeRange, .preferredTransform, .naturalSize); for t in s { _ = try await t.load(.timeRange, .preferredTransform) }
            open[u] = (a, v, s)
        }
        let video = try parts.map { p -> Lane.Bit in
            guard let t = open[(screens ? p.screen : nil) ?? p.film]?.1 else { throw CaptureError(L("이어 붙인 영상을 읽을 수 없습니다.")) }
            return .init(track: t, start: p.start, length: p.length, at: p.at, seat: p.seat)
        }
        let all = [Lane(.video, video)] + (0..<sounds).map { k in
            Lane(.audio, parts.flatMap { p in p.lanes.enumerated().filter { $0.element == k }.compactMap { i, _ in open[p.film].flatMap { $0.2.indices.contains(i) ? .init(track: $0.2[i], start: p.start, length: p.length, at: p.at) : nil } } })
        }
        return (all, open.values.map(\.0))
    }
}

/// 이은 동영상. 크기가 다른 영상이 섞였으면 canvas가 하나씩 맞춰 놓는다.
struct Cut: @unchecked Sendable {
    let film: AVAsset
    var canvas: AVVideoComposition?
    func item() -> AVPlayerItem { let i = AVPlayerItem(asset: film); i.videoComposition = canvas; return i }
    func pictures() -> AVAssetImageGenerator { let g = AVAssetImageGenerator(asset: film); g.appliesPreferredTrackTransform = true; g.videoComposition = canvas; return g }
}

extension Reel {
    static func compose(_ lanes: [Lane], _ plan: [Clip], size: CGSize) throws -> (film: AVMutableComposition, canvas: AVVideoComposition?) {
        let film = AVMutableComposition(), mixed = lanes.first { $0.mixed } != nil
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }
        let made = try lanes.map { l -> (Lane, AVMutableCompositionTrack) in
            guard let c = film.addMutableTrack(withMediaType: l.type, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError(L("동영상을 이을 수 없습니다.")) }
            if !mixed, let t = l.bits.first?.track { c.preferredTransform = t.preferredTransform }
            return (l, c)
        }
        var at = CMTime.zero, shown: [(from: CMTime, to: CMTime, bit: Lane.Bit)] = []
        for p in plan {
            let range = CMTimeRange(start: time(p.start), end: time(p.end)), length = p.rate == 1 ? range.duration : time(p.length)
            for (lane, to) in made {
                if p.isHold {
                    // 멈춘 동안에는 녹화한 소리가 없다. 화면이 소리보다 먼저 끝났으면 마지막 장면을 쓴다.
                    guard lane.type == .video, let b = lane.bits.last(where: { $0.at <= p.start + 1e-6 }) ?? lane.bits.first else { continue }
                    let have = b.track.timeRange, start = time(b.start) + (range.start - time(b.at))
                    try to.insertTimeRange(CMTimeRange(start: CMTimeMaximum(have.start, CMTimeMinimum(start, have.end - range.duration)), duration: range.duration), of: b.track, at: at)
                    if mixed { shown.append((at, at + length, b)) }
                    continue
                }
                for b in lane.bits {
                    let own = CMTimeRange(start: time(b.at), end: time(b.at + b.length)).intersection(range)
                    guard own.duration > .zero else { continue }
                    // 소리가 화면보다 짧을 수 있다. 있는 만큼만 넣는다.
                    let move = time(b.start) - time(b.at), have = CMTimeRange(start: own.start + move, duration: own.duration).intersection(b.track.timeRange)
                    if have.duration > .zero { try to.insertTimeRange(have, of: b.track, at: at + (have.start - move - range.start)) }
                    if mixed, lane.type == .video {
                        func laid(_ t: CMTime) -> CMTime { t == range.end ? at + length : at + (p.rate == 1 ? t - range.start : time((t - range.start).seconds / p.rate)) }
                        shown.append((laid(own.start), laid(own.end), b))
                    }
                }
            }
            if p.rate != 1 { film.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: length) }
            at = at + length
        }
        guard mixed, let track = made.first(where: { $0.0.type == .video })?.1 else { return (film, nil) }
        return (film, canvas(track, shown, size, end: at))
    }
    /// 때마다 그 영상의 크기와 방향에 맞춰 size 안에 놓는다. 남는 곳은 검다.
    private static func canvas(_ track: AVMutableCompositionTrack, _ shown: [(from: CMTime, to: CMTime, bit: Lane.Bit)], _ size: CGSize, end: CMTime) -> AVVideoComposition {
        let c = AVMutableVideoComposition()
        c.renderSize = size; c.frameDuration = CMTime(value: 1, timescale: 120); c.sourceTrackIDForFrameTiming = track.trackID
        c.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; c.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; c.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        var at = CMTime.zero
        c.instructions = shown.enumerated().compactMap { n, s in
            let to = n == shown.count - 1 ? CMTimeMaximum(end, s.to) : shown[n + 1].from
            guard to > at else { return nil }
            let i = AVMutableVideoCompositionInstruction(), l = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            i.timeRange = CMTimeRange(start: at, end: to); i.backgroundColor = CGColor(gray: 0, alpha: 1); at = to
            let t = s.bit.track.preferredTransform, box = CGRect(origin: .zero, size: s.bit.track.naturalSize).applying(t), r = s.bit.seat
            l.setTransform(t.concatenating(.init(translationX: -box.minX, y: -box.minY)).concatenating(.init(scaleX: r.width * size.width / box.width, y: r.height * size.height / box.height))
                .concatenating(.init(translationX: r.minX * size.width, y: r.minY * size.height)), at: .zero)
            i.layerInstructions = [l]
            return i
        }
        return c
    }
    /// 이어 붙인 원본에서 만든다. 저장하는 쪽이 쓴다.
    static func open(_ f: Footage, _ plan: [Clip], music: Backing?) async throws -> Cut {
        let l = try await f.lanes(), made = try withExtendedLifetime(l.keep) { try compose(l.all, plan.isEmpty ? [Clip(start: 0, end: f.duration)] : plan, size: f.size) }
        if let music { try await lay(music, into: made.film) }
        return Cut(film: made.film, canvas: made.canvas)
    }
    static func lay(_ music: Backing, into film: AVMutableComposition) async throws {
        var open: [String: (AVURLAsset, AVAssetTrack)] = [:]
        for f in Set((music.music.map { [$0.file] } ?? []) + (music.rows.joined() + music.voice).map(\.file)) { open[f] = try await Song.track(try Effect.url(f)) }
        try withExtendedLifetime(open) { try lay(music, { open[$0]?.1 }, into: film) }
    }
}
