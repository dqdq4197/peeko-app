import AppKit
import CoreImage
import CoreText

/// 말소리에서 받아 적은 자막 한 줄. 낱말의 때는 말이 담긴 파일에서 재므로, 장면을 지우거나 목소리를 옮기면 함께 따라간다.
struct Caption: Codable, Equatable, Identifiable {
    /// 저장할 때는 짧은 배열로 적는다. 긴 영상에는 낱말이 수천 개다.
    struct Word: Codable, Equatable {
        var text: String, start: Double, end: Double, doubt = false, others: [String] = [], tight = false
        init(_ text: String, _ start: Double, _ end: Double, doubt: Bool = false, others: [String] = [], tight: Bool = false) { self.text = text; self.start = start; self.end = end; self.doubt = doubt; self.others = others; self.tight = tight }
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            text = try c.decode(String.self); start = try Double(c.decode(Int.self)) / 1000; end = try Double(c.decode(Int.self)) / 1000
            let f = try c.isAtEnd ? 0 : c.decode(Int.self); doubt = f & 1 > 0; tight = f & 2 > 0
            while !c.isAtEnd { others.append(try c.decode(String.self)) }
        }
        func encode(to e: Encoder) throws {
            var c = e.unkeyedContainer()
            try c.encode(text); try c.encode(Int((start * 1000).rounded())); try c.encode(Int((end * 1000).rounded()))
            let f = (doubt ? 1 : 0) | (tight ? 2 : 0)
            if f > 0 || !others.isEmpty { try c.encode(f); for o in others { try c.encode(o) } }
        }
    }
    static let doubtful = 0.7
    var id = UUID()
    /// 입힌 목소리의 파일. 녹화한 소리에서 받아 적었으면 nil이고, 때는 원본의 때다.
    var file: String?
    var words: [Word]

    func checked(_ duration: Double) -> Caption? {
        guard file.map(MusicStore.valid) ?? true else { return nil }
        var c = self
        c.words = words.filter { !$0.text.isEmpty && $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end >= $0.start && (file != nil || $0.end <= duration + 0.5) }
        return c.words.isEmpty ? nil : c
    }

    // MARK: 줄 나누기

    /// 한 줄에 담을 만큼. 한글 한 자를 1로 센다.
    static let most = 20.0
    static func size(_ s: String) -> Double { s.unicodeScalars.reduce(0) { $0 + ($1.value > 0x1100 ? 1 : 0.55) } }
    static func text(_ all: [Word]) -> String { all.reduce(into: "") { out, w in if !out.isEmpty, !w.tight { out += " " }; out += w.text } }
    /// 문장이 끝나거나 쉬는 곳에서 줄을 바꾸고, 그래도 길면 쉼표나 숨을 쉬는 가운데쯤에서 나눈다.
    static func lines(_ all: [Heard], file: String? = nil) -> [Caption] {
        var runs: [[Heard]] = []
        for h in all { if let l = runs.last?.last, !l.ends, h.start - l.end < 0.6 { runs[runs.count - 1].append(h) } else { runs.append([h]) } }
        func halve(_ r: [Heard]) -> [[Heard]] {
            let sizes = r.map { size($0.text) + ($0.tight ? 0 : 0.55) }, all = sizes.reduce(0, +)
            guard all > most, r.count > 1 else { return [r] }
            var best = (cost: Double.infinity, at: 1), left = 0.0
            for i in 1..<r.count {
                left += sizes[i - 1]
                let cost = abs(all - left * 2) - (r[i - 1].text.last.map { ",、，".contains($0) } == true ? 9 : 0) - min(9, max(0, r[i].start - r[i - 1].end) * 30)
                if cost < best.cost { best = (cost, i) }
            }
            return halve(Array(r[..<best.at])) + halve(Array(r[best.at...]))
        }
        return runs.flatMap(halve).map { r in
            var w = r.map { Word($0.text, $0.start, $0.end, doubt: $0.sure < doubtful, others: $0.others, tight: $0.tight) }
            // 줄 끝의 마침표와 쉼표는 자막에 적지 않는다.
            func bare(_ s: String) -> String { var s = s; while let c = s.last, ".,。、，".contains(c), s.count > 1 { s.removeLast() }; return s }
            let k = w.count - 1; w[k].text = bare(w[k].text)
            w[k].others = w[k].others.map(bare).reduce(into: []) { if $1 != w[k].text, !$0.contains($1) { $0.append($1) } }
            return Caption(file: file, words: w)
        }
    }
    /// 고쳐 쓴 글에 때를 다시 매긴다. 그대로인 낱말은 때를 지키고, 바뀐 만큼만 글자 수대로 나눈다.
    static func retime(_ old: [Word], _ s: String) -> [Word] {
        guard !old.isEmpty else { return [] }
        let tight = old.contains(where: \.tight), new = tight ? chop(s, old) : s.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !new.isEmpty else { return [] }
        // 그대로 남은 낱말을 가장 많이 찾아 짝짓는다.
        var most = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices.reversed() { for j in new.indices.reversed() { most[i][j] = old[i].text == new[j] ? most[i + 1][j + 1] + 1 : max(most[i + 1][j], most[i][j + 1]) } }
        var out: [Word] = [], i = 0, j = 0
        /// 바뀐 말들을 그 자리의 때에 나눠 놓는다. gone은 사라진 낱말.
        func fill(_ gone: ArraySlice<Word>, _ words: ArraySlice<String>, next: Word?) {
            guard !words.isEmpty else { return }
            var words = Array(words), from = gone.first?.start ?? 0, to = gone.last?.end ?? 0, ahead: Word?
            if gone.isEmpty {
                // 새로 끼워 넣은 말은 옆말의 때를 나눠 쓴다.
                if let l = out.popLast() { words.insert(l.text, at: 0); from = l.start; to = l.end; ahead = l } else if let next { words.append(next.text); from = next.start; to = next.end; ahead = next }
            }
            let all = max(1, words.reduce(0) { $0 + size($1) }); var at = from
            for w in words { let e = min(to, at + (to - from) * size(w) / all); out.append(Word(w, at, e, doubt: ahead?.text == w && ahead?.doubt == true, others: ahead?.text == w ? ahead!.others : [], tight: tight)); at = e }
        }
        while i < old.count || j < new.count {
            let a = i, b = j
            while i < old.count || j < new.count, !(i < old.count && j < new.count && old[i].text == new[j] && most[i][j] == most[i + 1][j + 1] + 1) {
                if j >= new.count || i < old.count && most[i + 1][j] >= most[i][j + 1] { i += 1 } else { j += 1 }
            }
            let next = i < old.count ? old[i] : nil, borrows = a == i && b < j && out.isEmpty
            fill(old[a..<i], new[b..<j], next: next)
            if i < old.count { if !borrows { out.append(old[i]) }; i += 1; j += 1 }
        }
        return out
    }
    /// 띄어 쓰지 않는 글을 앞뒤의 같은 낱말과 나머지로 나눈다.
    private static func chop(_ s: String, _ old: [Word]) -> [String] {
        var rest = Substring(s.filter { !$0.isNewline }), head: [String] = [], tail: [String] = []
        for w in old { guard rest.hasPrefix(w.text) else { break }; head.append(w.text); rest = rest.dropFirst(w.text.count) }
        for w in old.dropFirst(head.count).reversed() { guard rest.hasSuffix(w.text) else { break }; tail.insert(w.text, at: 0); rest = rest.dropLast(w.text.count) }
        return head + (rest.isEmpty ? [] : [String(rest)]) + tail
    }

    // MARK: 이은 때

    struct Key: Hashable { var id: UUID, from: Int }
    /// 이은 때에 놓인 한 줄. 지운 장면의 낱말은 빠져 있다.
    struct Shown: Equatable, Identifiable {
        struct Spot: Equatable { var word: Word, index: Int, start: Double, end: Double }
        var cap: UUID, file: String?, start: Double, end: Double, words: [Spot]
        var id: Key { Key(id: cap, from: words[0].index) }
        var text: String { Caption.text(words.map(\.word)) }
    }
    static let linger = 0.35
    static func placed(_ all: [Caption], _ reel: Reel, _ spoken: [Say.Spot]) -> [Shown] {
        var out: [Shown] = []
        for c in all {
            var row: [Shown.Spot] = []
            func close() { if let f = row.first, let l = row.last { out.append(Shown(cap: c.id, file: c.file, start: f.start, end: l.end, words: row)) }; row = [] }
            let own = spoken.filter { $0.say.file == c.file }
            for (i, w) in c.words.enumerated() {
                let mid = (w.start + w.end) / 2; var a = 0.0, b = 0.0
                if c.file == nil { guard !reel.isCut(mid) else { continue }; a = reel.joined(w.start); b = reel.joined(w.end) }
                else { guard let p = own.first(where: { mid >= $0.say.skip && mid < $0.say.skip + $0.length }) else { continue }; a = p.at + max(0, w.start - p.say.skip); b = p.at + min(p.length, w.end - p.say.skip) }
                // 한 줄의 말이 멀리 떨어지게 옮겨졌으면 따로 보인다.
                if let l = row.last, a - l.end > 2.5 || a < l.start { close() }
                row.append(.init(word: w, index: i, start: a, end: b))
            }
            close()
        }
        // 입힌 목소리와 겹치면 녹화할 때의 말은 비켜 준다.
        let over = out.filter { $0.file != nil }.sorted { $0.start < $1.start }
        if !over.isEmpty { out.removeAll { s in s.file == nil && over.contains { $0.start < s.end - 0.2 && $0.end > s.start + 0.2 } } }
        out.sort { $0.start < $1.start }
        for i in out.indices {
            let next = i + 1 < out.count ? out[i + 1].start - 0.05 : reel.total
            out[i].start = max(i > 0 ? out[i - 1].end : 0, out[i].start - 0.05)
            // 말이 끝나도 읽을 틈을 준다. 사이가 짧으면 다음 줄까지 이어 깜빡이지 않게 한다.
            let want = max(out[i].end + linger, out[i].start + 0.9)
            out[i].end = next - want < 0.25 && next < want + 0.25 ? max(out[i].start, next) : want
        }
        return out.filter { $0.end - $0.start >= 0.1 }
    }
    /// 다른 프로그램에서 여는 자막 파일(SRT). 때는 저장될 영상의 처음부터 잰다.
    static func srt(_ all: [Shown], _ t: Trim) -> String {
        func clock(_ s: Double) -> String { let n = Int((s * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", n / 3_600_000, n / 60_000 % 60, n / 1000 % 60, n % 1000) }
        return all.filter { $0.end > t.start + 0.05 && $0.start < t.end - 0.05 }.enumerated().map { i, s in "\(i + 1)\n\(clock(max(0, s.start - t.start))) --> \(clock(min(t.length, s.end - t.start)))\n\(s.text)\n" }.joined(separator: "\n")
    }
}

/// 자막의 모양. 모든 줄이 함께 쓴다.
struct CaptionLook: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case plain, flow, spot
        var name: String { switch self { case .plain: L("기본"); case .flow: L("차례로"); case .spot: L("짚기") } }
    }
    /// 짚는 칸의 색과 그 위의 글자가 검은지.
    static let tints: [(name: String, rgb: (Double, Double, Double), dark: Bool)] = [(L("분홍"), (0.84, 0.27, 0.49), false), (L("파랑"), (0.16, 0.46, 0.95), false), (L("초록"), (0.13, 0.55, 0.36), false), (L("노랑"), (1, 0.8, 0.25), true), (L("흰색"), (0.97, 0.97, 0.97), true)]
    var style = Style.plain, size = 1.0, y = 1.0, tint = 0
    /// 영상에 새길지. 끄면 자막 파일로만 쓴다.
    var burn = true
    var checked: CaptionLook { var l = self; if !size.isFinite || !(0.5...2.5).contains(size) { l.size = 1 }; if ![0, 0.5, 1].contains(y) { l.y = 1 }; if !Self.tints.indices.contains(tint) { l.tint = 0 }; return l }
}

/// 한 줄을 화면에 맞춰 짠 모습.
struct CaptionArt {
    let font: CGFloat, look: CaptionLook, spots: [Caption.Shown.Spot]
    private(set) var rects: [CGRect] = [], rows: [Int] = [], box = CGSize.zero
    var tall: CGFloat { font * 1.36 }
    var pad: CGSize { CGSize(width: font * 0.78, height: font * 0.42) }
    var radius: CGFloat { font * 0.52 }
    /// 그때 낱말이 또렷한 정도(0~12)와 짚는 칸.
    struct State: Equatable { var lit: [UInt8] = [], chip = CGRect.zero, glow: UInt8 = 0 }

    init(_ s: Caption.Shown, _ look: CaptionLook, card: CGSize, font size: CGFloat? = nil) {
        font = size ?? NoteArt.font(.sub, look.size, card); self.look = look; spots = s.words
        let f = NoteArt.face(.sub, font), space = font * (look.style == .spot ? 0.46 : 0.3), most = max(font * 3, card.width * (card.width < card.height ? 0.88 : 0.74) - pad.width * 2)
        let wide = spots.map { CGFloat(CTLineGetTypographicBounds(Self.line($0.word.text, f, .white), nil, nil, nil)) }, gaps = spots.map { $0.word.tight ? CGFloat(0) : space }
        func wrap(_ w: CGFloat) -> [[Int]] {
            var out: [[Int]] = [], at: CGFloat = 0
            for i in wide.indices { if !out.isEmpty, at + gaps[i] + wide[i] <= w + 0.01 { out[out.count - 1].append(i); at += gaps[i] + wide[i] } else { out.append([i]); at = wide[i] } }
            return out
        }
        func width(_ r: [Int]) -> CGFloat { r.reduce(0) { $0 + wide[$1] + ($1 == r[0] ? 0 : gaps[$1]) } }
        var all = wrap(most)
        if all.count > 1 {
            // 두 줄이면 길이를 고르게 나눈다.
            var lo: CGFloat = 0, hi = most
            for _ in 0..<14 { let mid = (lo + hi) / 2, r = wrap(mid); if r.count <= all.count, r.allSatisfy({ width($0) <= most }) { hi = mid } else { lo = mid } }
            all = wrap(hi)
        }
        let inner = all.map(width).max() ?? 0
        box = CGSize(width: ceil(inner + pad.width * 2), height: ceil(tall * CGFloat(all.count) + pad.height * 2))
        for (n, r) in all.enumerated() {
            var x = (box.width - width(r)) / 2
            for i in r { if i != r[0] { x += gaps[i] }; rects.append(CGRect(x: x, y: box.height - pad.height - tall * CGFloat(n + 1), width: wide[i], height: tall)); rows.append(n); x += wide[i] }
        }
    }
    private static func line(_ s: String, _ f: NSFont, _ c: NSColor) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])) }

    private static func ramp(_ t: Double, _ over: Double) -> Double { let k = min(1, max(0, t / over)); return k * k * (3 - 2 * k) }
    func state(_ u: Double) -> State {
        switch look.style {
        case .plain: return State()
        case .flow: return State(lit: spots.map { UInt8((Self.ramp(u - $0.start + 0.06, 0.18) * 12).rounded()) })
        case .spot:
            let i = spots.lastIndex { u >= $0.start - 0.05 } ?? 0, t = u - spots[i].start + 0.05
            func chip(_ i: Int) -> CGRect { rects[i].insetBy(dx: -font * 0.2, dy: font * 0.06) }
            var r = chip(i); var glow = i == 0 ? Self.ramp(t, 0.12) : 1
            if i > 0 {
                let k = CGFloat(Self.ramp(t, 0.13)), p = chip(i - 1)
                // 줄이 바뀌면 화면을 가로질러 날지 않고 새 자리에서 켜진다.
                if rows[i] == rows[i - 1] { r = CGRect(x: p.minX + (r.minX - p.minX) * k, y: r.minY, width: p.width + (r.width - p.width) * k, height: r.height) } else { glow = Double(k) }
            }
            r.origin.x = (r.minX * 2).rounded() / 2; r.size.width = (r.width * 2).rounded() / 2
            return State(chip: r, glow: UInt8((glow * 12).rounded()))
        }
    }
    /// 글자와 짚는 칸. 바탕의 유리는 뒤 화면이 있어야 하므로 따로 만든다.
    func draw(_ s: State, space: CGColorSpace, scale k: CGFloat = 1) -> CGImage? {
        let w = Int(ceil(box.width * k)), h = Int(ceil(box.height * k))
        guard w > 0, h > 0, w < 16000, h < 16000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: k, y: k)
        let t = max(1, font * 0.035), f = NoteArt.face(.sub, font), up = (tall - (f.ascender - f.descender)) / 2 - f.descender
        c.addPath(FaceReader.path(CGRect(origin: .zero, size: box).insetBy(dx: t / 2, dy: t / 2), radius)); c.setStrokeColor(CGColor(gray: 1, alpha: 0.16)); c.setLineWidth(t); c.strokePath()
        let tint = CaptionLook.tints[look.tint]
        if s.glow > 0 { c.addPath(FaceReader.path(s.chip, font * 0.3)); c.setFillColor(CGColor(srgbRed: tint.rgb.0, green: tint.rgb.1, blue: tint.rgb.2, alpha: Double(s.glow) / 12)); c.fillPath() }
        func words(_ color: (Int) -> NSColor) { for (i, p) in spots.enumerated() { c.textPosition = CGPoint(x: rects[i].minX, y: rects[i].minY + up); CTLineDraw(Self.line(p.word.text, f, color(i)), c) } }
        words { i in s.lit.isEmpty ? .white : NSColor(white: 1, alpha: 0.46 + 0.54 * Double(s.lit[i]) / 12) }
        if s.glow > 0, tint.dark {
            // 밝은 칸이 지나가는 만큼만 글자가 검게 바뀐다.
            c.saveGState(); c.addPath(FaceReader.path(s.chip, font * 0.3)); c.clip(); words { _ in NSColor(white: 0.08, alpha: Double(s.glow) / 12) }; c.restoreGState()
        }
        return c.makeImage()
    }
}

/// 때를 주면 그때의 자막을 화면에 얹는다. 미리보기와 저장, GIF가 이것 하나를 쓴다.
final class CaptionFilm: @unchecked Sendable {
    /// 화면이 멈춰 있어도 새로 그려야 하는지 가린다.
    struct Mark: Equatable { var id: Caption.Key, alpha: UInt8, state: CaptionArt.State }
    struct Item { let shown: Caption.Shown, art: CaptionArt, box: CGRect, soft: (Bool, Bool) }
    let card: CGSize
    private let all: [Caption.Shown], look: CaptionLook, busy: [(start: Double, end: Double, box: CGRect)]
    /// 수천 줄을 미리 짜면 크기 하나를 바꿀 때마다 한참 멈춘다. 보일 때 한 줄씩 짠다.
    private var made: [Int: Item] = [:]
    var items: [Item] { all.indices.map(set) }
    private let space: CGColorSpace, scale: CGFloat
    private let lock = NSLock()
    private var last: (id: Caption.Key, state: CaptionArt.State, image: CGImage)?, shape: (size: CGSize, image: CGImage)?

    /// busy는 다른 글이 놓인 때와 자리(왼쪽 위 기준). 겹치면 그 위나 아래로 비켜난다.
    init?(_ all: [Caption.Shown], _ look: CaptionLook, card: CGSize, space: CGColorSpace, scale: CGFloat = 1, busy: [(start: Double, end: Double, box: CGRect)] = []) {
        guard !all.isEmpty, card.width > 20, card.height > 20 else { return nil }
        self.card = card; self.space = space; self.scale = scale; self.all = all; self.look = look; self.busy = busy
    }
    private func set(_ i: Int) -> Item {
        lock.lock(); defer { lock.unlock() }
        if let m = made[i] { return m }
        let m = NoteArt.margin(card), gap = m * 0.35, s = all[i]
        var a = CaptionArt(s, look, card: card)
        for _ in 0..<12 where a.box.height > card.height - m * 2 || a.box.width > card.width - m { a = CaptionArt(s, look, card: card, font: a.font * 0.88) }
        var r = CGRect(x: (card.width - a.box.width) / 2, y: min(card.height - m - a.box.height, max(m, card.height * look.y - a.box.height / 2)), width: a.box.width, height: a.box.height)
        for _ in 0..<2 { for b in busy where b.start < s.end && b.end > s.start && b.box.insetBy(dx: -gap, dy: -gap + 0.5).intersects(r) {
            let up = b.box.minY - gap - r.height, down = b.box.maxY + gap
            if look.y > 0 ? up >= m : down + r.height > card.height - m { r.origin.y = max(m, up) } else { r.origin.y = min(card.height - m - r.height, down) }
        } }
        r.origin.x = r.minX.rounded(); r.origin.y = r.minY.rounded()
        let item = Item(shown: s, art: a, box: r, soft: (i == 0 || s.start - all[i - 1].end > 0.1, i + 1 == all.count || all[i + 1].start - s.end > 0.1))
        made[i] = item; return item
    }
    func item(_ t: Double) -> Item? {
        var lo = 0, hi = all.count
        while lo < hi { let m = (lo + hi) / 2; if all[m].start <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 && t < all[lo - 1].end ? set(lo - 1) : nil
    }
    func mark(_ t: Double) -> Mark? {
        guard let i = item(t) else { return nil }
        let a = min(i.soft.0 ? (t - i.shown.start) / 0.14 : 1, i.soft.1 ? (i.shown.end - t) / 0.14 : 1)
        return Mark(id: i.shown.id, alpha: UInt8((Zoom.ease(min(1, max(0, a))) * 24).rounded()), state: i.art.state(t))
    }
    /// 바뀌지 않았으면 그려 둔 것을 다시 쓴다.
    func image(_ i: Item, _ s: CaptionArt.State) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let l = last, l.id == i.shown.id, l.state == s { return l.image }
        guard let made = i.art.draw(s, space: space, scale: scale) else { return nil }
        last = (i.shown.id, s, made); return made
    }
    private func mask(_ s: CGSize, _ radius: CGFloat) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let m = shape, m.size == s { return m.image }
        guard let c = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        c.addPath(FaceReader.path(CGRect(origin: .zero, size: s), radius)); c.setFillColor(.white); c.fillPath()
        shape = c.makeImage().map { (s, $0) }; return shape?.image
    }
    /// 왼쪽 아래가 0인 화면 그림에 얹는다.
    func lay(_ t: Double, over under: CIImage) -> CIImage {
        guard let m = mark(t), m.alpha > 0, let i = item(t), let words = image(i, m.state), let shape = mask(i.box.size, i.art.radius) else { return under }
        let u = NoteArt.unit(card), all = CGRect(origin: .zero, size: card), a = CGFloat(m.alpha) / 24
        let r = CGRect(x: i.box.minX, y: (card.height - i.box.maxY).rounded(), width: i.box.width, height: i.box.height)
        func put(_ c: CGImage) -> CIImage {
            let p = CIImage(cgImage: c, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
            return a > 0.998 ? p : p.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: a), "inputGVector": CIVector(x: 0, y: a), "inputBVector": CIVector(x: 0, y: 0, z: a), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
        }
        let glass = under.clampedToExtent().cropped(to: r.insetBy(dx: -u * 6, dy: -u * 6)).clampedToExtent().applyingGaussianBlur(sigma: u * 1.5).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: r)
        let dark = CIImage(color: CIColor(red: 0.09, green: 0.09, blue: 0.105, alpha: NoteStage.dark)).cropped(to: r).composited(over: glass)
        return put(words).composited(over: dark.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: put(shape)]).composited(over: under)).cropped(to: all)
    }
}
