import AppKit
import CoreImage
import CoreText

/// 영상 위에 얹는 설명 글. 때는 원본의 때로 잰다.
struct Note: Codable, Equatable, Identifiable {
    enum Style: String, Codable, CaseIterable {
        case pill, call, title, sub
        var name: String { switch self { case .pill: L("알약"); case .call: L("말풍선"); case .title: L("제목"); case .sub: L("해설") } }
        /// 처음 놓이는 높이. 0은 위 끝, 1은 아래 끝이다.
        var rest: Double { self == .title ? 0.5 : 1 }
    }
    static let least = 0.5, most = 2.5, shortest = 0.6, usual = 2.5, longest = 200, sizes: [Double] = [0.8, 1, 1.3]
    static func name(_ size: Double) -> String { size < 0.95 ? L("작게") : size > 1.1 ? L("크게") : L("보통") }
    var id = UUID()
    var start: Double, end: Double, text = "", style = Style.pill, size = 1.0
    /// 가운데의 자리(0~1, 왼쪽 위 기준). 끝에 붙이면 0이나 1로 두어, 글이 길어져도 끝에 붙어 있다.
    var x = 0.5, y = 1.0
    /// 말풍선이 가리키는 곳과, 번호를 붙일지.
    var tip: NoteTip?, step: Bool?
    var length: Double { end - start }
    var numbered: Bool { style == .call && step == true }
    /// 번호만 있는 말풍선은 글이 없어도 된다.
    var blank: Bool { text.isEmpty && !numbered }
    /// 나오는 차례대로 매긴 번호.
    static func numbers(_ all: [Note]) -> [UUID: Int] {
        Dictionary(uniqueKeysWithValues: all.filter(\.numbered).sorted { $0.start < $1.start }.enumerated().map { ($1.id, $0 + 1) })
    }

    /// 깨졌거나 겹치는 글은 버린다.
    static func checked(_ all: [Note], _ duration: Double) -> [Note] {
        all.sorted { $0.start < $1.start }.reduce(into: []) { out, n in
            guard n.start >= 0, n.end <= duration + 0.01, n.length > 0, n.start >= (out.last?.end ?? 0) - 1e-6, !n.blank, [n.x, n.y, n.size].allSatisfy(\.isFinite) else { return }
            var n = n
            n.x = min(1, max(0, n.x)); n.y = min(1, max(0, n.y)); n.size = min(most, max(least, n.size)); n.text = String(n.text.prefix(longest))
            if n.style == .call || n.tip != nil { n.tip = n.tip?.checked ?? NoteTip() }
            out.append(n)
        }
    }
}

/// 글에서 찾은 토막. 단축키는 자판 모양으로 그린다.
enum NoteRun: Equatable {
    case text(String), key(String)

    private static let words = ["cmd": "⌘", "command": "⌘", "ctrl": "⌃", "control": "⌃", "opt": "⌥", "option": "⌥", "alt": "⌥", "shift": "⇧"]
    private static let named = ["space": "Space", "스페이스": "Space", "enter": "⏎", "return": "⏎", "tab": "⇥", "esc": "Esc", "⎋": "Esc", "␣": "Space", "delete": "⌫"]   // 옮기지 않음: 쓴 글에서 찾는 말
    /// 자판으로 그릴 화살표에 붙이는 보이지 않는 표시. 말 사이에 적은 '파일 → 열기'와 가린다.
    static let mark = "\u{FE0E}"
    static func arrow(_ s: String) -> String { "←↑↓→".contains(s) ? s + mark : s }
    private static let hold = "(?:[⌘⌥⇧⌃](?:\\s?\\+\\s?)?|(?<![A-Za-z])(?:cmd|command|ctrl|control|option|opt|alt|shift)\\s?\\+\\s?)"
    private static let press = "(?:(?:space|스페이스|enter|return|tab|esc|delete|f1[0-2]|f[1-9])(?![A-Za-z0-9])|[A-Za-z0-9](?![A-Za-z0-9])|[←→↑↓]\\uFE0E?|[⏎↩⌫⇥⎋␣\\[\\]\\\\;',./=\\-`])"   // 옮기지 않음: 쓴 글에서 찾는 말
    private static let find = try! NSRegularExpression(pattern: "\(hold)+\(press)|[←→↑↓]\\uFE0E|[⌘⌥⇧⌃⏎↩⌫⇥⎋␣]", options: .caseInsensitive)
    private static let part = try! NSRegularExpression(pattern: "\(hold)|\(press)|[⌘⌥⇧⌃]", options: .caseInsensitive)

    /// ⌘C나 cmd+C처럼 적은 곳을 찾는다.
    static func parse(_ s: String) -> [NoteRun] {
        let all = s as NSString
        var out: [NoteRun] = [], at = 0
        for m in find.matches(in: s, range: NSRange(location: 0, length: all.length)) {
            if m.range.location > at { out.append(.text(all.substring(with: NSRange(location: at, length: m.range.location - at)))) }
            for p in part.matches(in: s, range: m.range) { out.append(.key(cap(all.substring(with: p.range)))) }
            at = NSMaxRange(m.range)
        }
        if at < all.length { out.append(.text(all.substring(from: at))) }
        return out
    }
    private static func cap(_ s: String) -> String {
        let s = s.replacingOccurrences(of: mark, with: ""), t = s.count > 1 ? s.trimmingCharacters(in: CharacterSet(charactersIn: " +")) : s, low = t.lowercased()
        return words[low] ?? named[low] ?? t.uppercased()
    }
}

/// 글 하나를 놓을 화면에 맞춰 짠 모습. 미리보기와 저장, GIF가 이것 하나를 쓴다.
struct NoteArt {
    let style: Note.Style, font: CGFloat, card: CGSize
    /// 글 앞에 붙는 번호.
    var step: Int?
    /// 번호만 있고 글이 없다.
    private(set) var alone = false
    var badge: CGFloat { step == nil || style != .call ? 0 : font * 1.26 }
    /// 번호 때문에 글이 오른쪽으로 밀린 만큼.
    var lead: CGFloat { badge == 0 || alone ? 0 : badge + font * 0.42 - trim }
    private var trim: CGFloat { font * 0.4 }
    private(set) var lines: [[NoteRun]] = []
    /// 글 상자의 크기.
    private(set) var box = CGSize.zero

    /// 크기를 재는 자. 세로로 긴 화면에서도 읽을 만한 크기가 되게 한다.
    static func unit(_ card: CGSize) -> CGFloat { min(card.width * 1.25, card.height * 1.2) / 100 }
    static func margin(_ card: CGSize) -> CGFloat { unit(card) * 4 }
    static func font(_ s: Note.Style, _ size: Double, _ card: CGSize) -> CGFloat { unit(card) * size * (s == .title ? 5.8 : 2.8) }
    static func face(_ s: Note.Style, _ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: s == .title ? .bold : .semibold) }
    var pad: CGSize { switch style { case .pill: CGSize(width: font * 1.05, height: font * 0.52); case .call: CGSize(width: font * 0.95, height: font * 0.5); case .title: CGSize(width: font * 0.2, height: font * 0.1); case .sub: CGSize(width: font * 0.6, height: font * 0.3) } }
    var tall: CGFloat { font * 1.32 }
    var widest: CGFloat { max(1, min(card.width - Self.margin(card) * 2, card.width * 0.84, style == .call ? Self.unit(card) * 58 : .infinity) - pad.width * 2 - lead) }
    var radius: CGFloat { style == .pill ? tall / 2 + pad.height : font * 0.28 }

    init(style: Note.Style, font: CGFloat, card: CGSize, step: Int? = nil) { self.style = style; self.font = font; self.card = card; self.step = step }
    init(_ n: Note, card: CGSize, step: Int? = nil) {
        var a = NoteArt(style: n.style, font: Self.font(n.style, n.size, card), card: card, step: step)
        a.alone = a.badge > 0 && n.text.isEmpty
        a.fit(n.text)
        // 너무 길어 화면을 넘으면 들어갈 때까지 줄인다.
        for _ in 0..<20 where a.box.height > card.height - Self.margin(card) * 2 { a = NoteArt(style: n.style, font: a.font * 0.9, card: card, step: step); a.fit(n.text) }
        self = a
    }
    mutating func size(for text: CGSize) { box = alone ? CGSize(width: tall + pad.height * 2, height: tall + pad.height * 2) : CGSize(width: text.width + pad.width * 2 + lead, height: text.height + pad.height * 2) }

    // MARK: 줄 나누기

    private func line(_ s: String, _ size: CGFloat? = nil, _ color: NSColor = .white) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: Self.face(style, size ?? font), .foregroundColor: color]))
    }
    private func width(_ s: String) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line(s), nil, nil, nil)) }
    private var capTall: CGFloat { font * 1.16 }
    private var capGap: CGFloat { font * 0.14 }
    private func capWide(_ k: String) -> CGFloat { max(capTall, CGFloat(CTLineGetTypographicBounds(line(k, font * 0.8), nil, nil, nil)) + font * 0.56) }
    private func width(_ runs: [NoteRun]) -> CGFloat {
        var w: CGFloat = 0
        for (i, r) in runs.enumerated() {
            switch r { case .text(let s): w += width(s); case .key(let k): w += capWide(k) }
            if i + 1 < runs.count, gaps(r, runs[i + 1]) { w += capGap }
        }
        return w
    }
    private func gaps(_ a: NoteRun, _ b: NoteRun) -> Bool { if case .text = a, case .text = b { return false }; return true }

    /// 낱말 사이에서만 줄을 바꾼다. 한 줄보다 긴 낱말만 글자 사이에서 나눈다.
    private func words(_ s: String) -> [[NoteRun]] {
        var out: [[NoteRun]] = [[]]
        for r in NoteRun.parse(s) {
            guard case .text(let t) = r else { out[out.count - 1].append(r); continue }
            for (i, w) in t.components(separatedBy: " ").enumerated() {
                if i > 0 { out.append([]) }
                if !w.isEmpty { out[out.count - 1].append(.text(w)) }
            }
        }
        return out.filter { !$0.isEmpty }.flatMap(chop)
    }
    private func chop(_ word: [NoteRun]) -> [[NoteRun]] {
        guard width(word) > widest, word.count == 1, case .text(let s) = word[0] else { return [word] }
        var out: [[NoteRun]] = [], now = ""
        for c in s { if !now.isEmpty, width(now + String(c)) > widest { out.append([.text(now)]); now = "" }; now.append(c) }
        return out + [[.text(now)]]
    }
    private func wrap(_ words: [(runs: [NoteRun], w: CGFloat)], _ most: CGFloat, _ space: CGFloat) -> [[Int]] {
        var out: [[Int]] = [], at: CGFloat = 0
        for (i, w) in words.enumerated() {
            if !out.isEmpty, at + space + w.w <= most + 0.01 { out[out.count - 1].append(i); at += space + w.w } else { out.append([i]); at = w.w }
        }
        return out
    }
    private mutating func fit(_ text: String) {
        let space = width("가 가") - width("가가")   // 옮기지 않음: 빈칸의 폭을 재는 글
        for p in text.components(separatedBy: "\n") {
            let all = words(p).map { ($0, width($0)) }
            guard !all.isEmpty else { lines.append([]); continue }
            // 줄 수가 늘지 않는 데까지 폭을 좁혀, 마지막 줄에 한 낱말만 남지 않게 고르게 나눈다.
            var rows = wrap(all, widest, space)
            if rows.count > 1 {
                var lo: CGFloat = 0, hi = widest
                for _ in 0..<14 { let mid = (lo + hi) / 2, r = wrap(all, mid, space); if r.count <= rows.count, r.allSatisfy({ $0.reduce(-space) { $0 + space + all[$1].1 } <= widest }) { hi = mid } else { lo = mid } }
                rows = wrap(all, hi, space)
            }
            lines += rows.map { row in
                var out: [NoteRun] = []
                for (n, i) in row.enumerated() {
                    var next = all[i].0
                    if n > 0 {
                        // 이어지는 글은 하나로 모아야 글자 사이가 고르다.
                        if case .text(let a)? = out.last { out.removeLast(); if case .text(let b) = next[0] { next[0] = .text(a + " " + b) } else { next.insert(.text(a + " "), at: 0) } }
                        else if case .text(let b) = next[0] { next[0] = .text(" " + b) } else { next.insert(.text(" "), at: 0) }
                    }
                    out += next
                }
                return out
            }
        }
        size(for: CGSize(width: ceil(lines.map { width($0) }.max() ?? 0), height: tall * CGFloat(max(1, lines.count))))
    }

    // MARK: 그리기

    /// 글이 놓이는 자리(화면의 왼쪽 위 기준).
    func frame(_ x: Double, _ y: Double) -> CGRect {
        let m = Self.margin(card)
        func at(_ c: Double, _ all: CGFloat, _ size: CGFloat) -> CGFloat { size > all - m * 2 ? (all - size) / 2 : min(all - m - size, max(m, all * c - size / 2)) }
        return CGRect(x: at(x, card.width, box.width), y: at(y, card.height, box.height), width: box.width, height: box.height)
    }
    /// 그림자가 번질 자리.
    var bleed: CGFloat { style == .title ? ceil(font * 0.4) : 1 }
    /// 글자와 바탕. 알약의 유리는 뒤 화면이 있어야 하므로 따로 만든다.
    /// 쓰는 동안에는 글 대신 번호만 그린다.
    func draw(space: CGColorSpace, scale k: CGFloat = 1, words: Bool = true) -> CGImage? {
        let w = Int(ceil((box.width + bleed * 2) * k)), h = Int(ceil((box.height + bleed * 2) * k))
        guard w > 0, h > 0, w < 16000, h < 16000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: k, y: k); c.translateBy(x: bleed, y: bleed)
        let r = CGRect(origin: .zero, size: box)
        if style == .sub { c.addPath(FaceReader.path(r, radius)); c.setFillColor(CGColor(gray: 0, alpha: 0.8)); c.fillPath() }
        if style == .pill { let t = max(1, font * 0.035); c.addPath(FaceReader.path(r.insetBy(dx: t / 2, dy: t / 2), radius)); c.setStrokeColor(CGColor(gray: 1, alpha: 0.16)); c.setLineWidth(t); c.strokePath() }
        if style == .title { c.setShadow(offset: CGSize(width: 0, height: -font * 0.03 * k), blur: font * 0.28 * k, color: CGColor(gray: 0, alpha: 0.55)) }
        let f = Self.face(style, font), up = (tall - (f.ascender - f.descender)) / 2 - f.descender
        if badge > 0, let step {
            let y = box.height - pad.height - tall / 2, x = alone ? box.width / 2 : pad.width - trim + badge / 2, r = badge / 2
            c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: badge, height: badge))
            let l = line("\(step)", font * (step > 9 ? 0.66 : 0.78), NSColor(white: 0.13, alpha: 1)), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
            c.textPosition = CGPoint(x: x - b.midX, y: y - b.midY); CTLineDraw(l, c)
        }
        guard words else { return c.makeImage() }
        for (i, runs) in lines.enumerated() {
            // 번호 옆의 여러 줄은 왼쪽을 맞춘다.
            var x = lead > 0 ? pad.width + lead : (box.width - width(runs)) / 2
            let base = box.height - pad.height - tall * CGFloat(i + 1) + up, mid = base + f.capHeight / 2
            for (j, r) in runs.enumerated() {
                switch r {
                case .text(let s): c.textPosition = CGPoint(x: x, y: base); CTLineDraw(line(s), c); x += width(s)
                case .key(let s): cap(s, CGRect(x: x, y: mid - capTall / 2, width: capWide(s), height: capTall), c); x += capWide(s)
                }
                if j + 1 < runs.count, gaps(r, runs[j + 1]) { x += capGap }
            }
        }
        return c.makeImage()
    }
    /// 밝은 자판 하나. 아래쪽에 두께를 살짝 보인다.
    private func cap(_ s: String, _ r: CGRect, _ c: CGContext) {
        let bend = font * 0.26, lip = font * 0.07
        c.addPath(FaceReader.path(r, bend)); c.setFillColor(CGColor(gray: 0.62, alpha: 1)); c.fillPath()
        c.saveGState(); c.setShadow(offset: .zero, blur: 0, color: nil)
        let top = CGRect(x: r.minX, y: r.minY + lip, width: r.width, height: r.height - lip)
        c.addPath(FaceReader.path(top, bend)); c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fillPath()
        let l = line(s, font * 0.8, NSColor(white: 0.13, alpha: 1)), f = Self.face(style, font * 0.8), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        // 기호는 모양의 가운데를, 글자는 대문자 높이의 가운데를 맞춘다.
        let plain = s.allSatisfy { $0.isASCII }
        c.textPosition = CGPoint(x: top.midX - b.midX, y: plain ? top.midY - f.capHeight / 2 : top.midY - b.midY); CTLineDraw(l, c)
        c.restoreGState()
    }
}

/// 때를 주면 그때의 글을 화면에 얹는다. 때는 이은 때. 그림은 미리 만들어 두고 자리와 진하기만 바꾼다.
struct NoteFilm: @unchecked Sendable {
    static let rise = 0.38, fall = 0.24, dim = 0.46
    /// 나타나고 사라지는 정도. drop은 제자리에서 아래로 내려온 만큼(0~1).
    struct Beat: Equatable { var id: UUID, alpha: Double, drop: Double }
    private struct Item { let id: UUID, start: Double, end: Double, style: Note.Style, box: CGRect, bleed: CGFloat, image: CGImage, mask: CGImage?, art: NoteArt, tip: NoteTip? }
    let card: CGSize
    private let space: CGColorSpace
    /// 말소리에서 받아 적은 자막. 설명 글 위에 얹는다.
    private let captions: CaptionFilm?
    private let items: [Item], context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// notes는 이은 때로 옮긴 것.
    init?(_ notes: [Note], card: CGSize, space: CGColorSpace, captions: CaptionFilm? = nil) {
        self.card = card; self.space = space; self.captions = captions
        let steps = Note.numbers(notes)
        items = notes.compactMap { n in
            let a = NoteArt(n, card: card, step: steps[n.id])
            guard !n.blank, let image = a.draw(space: space) else { return nil }
            let r = a.frame(n.x, n.y).integral, box = CGRect(origin: r.origin, size: a.box)
            return Item(id: n.id, start: n.start, end: n.end, style: n.style, box: box, bleed: a.bleed, image: image, mask: n.style == .pill ? Self.mask(box.size, a.radius) : nil, art: a, tip: n.style == .call ? n.tip ?? NoteTip() : nil)
        }
        if items.isEmpty, captions == nil { return nil }
    }
    private static func mask(_ s: CGSize, _ radius: CGFloat) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(ceil(s.width)), height: Int(ceil(s.height)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        c.addPath(FaceReader.path(CGRect(origin: .zero, size: s), radius)); c.setFillColor(.white); c.fillPath()
        return c.makeImage()
    }
    static func beat(_ id: UUID, _ start: Double, _ end: Double, _ t: Double) -> Beat? {
        guard t >= start, t < end else { return nil }
        let k = min(1, (t - start) / rise), out = Zoom.ease(min(1, (end - t) / fall))
        return Beat(id: id, alpha: min(Zoom.ease(min(1, k * 1.4)), out), drop: pow(1 - k, 3))
    }
    func beat(_ t: Double) -> Beat? { items.last { t >= $0.start && t < $0.end }.flatMap { Self.beat($0.id, $0.start, $0.end, t) } }

    /// 그때 보이는 것. 달라졌을 때만 새로 그린다.
    struct Mark: Equatable { var note: Beat?, caption: CaptionFilm.Mark? }
    func mark(_ t: Double) -> Mark? { let n = beat(t), c = captions?.mark(t); return n == nil && c == nil ? nil : Mark(note: n, caption: c) }

    /// 왼쪽 아래가 0인 화면 그림에 얹는다.
    func lay(_ t: Double, view: CGRect = .unit, over under: CIImage) -> CIImage { let i = note(t, view: view, over: under); return captions?.lay(t, over: i) ?? i }
    /// view는 그때 보이는 원본의 자리. 말풍선이 가리키는 곳을 찾는 데 쓴다.
    private func note(_ t: Double, view: CGRect, over under: CIImage) -> CIImage {
        guard let b = beat(t), b.alpha > 0.002, let i = items.first(where: { $0.id == b.id }) else { return under }
        let u = NoteArt.unit(card), all = CGRect(origin: .zero, size: card), a = CGFloat(b.alpha), sunk = b.drop
        let r = CGRect(x: i.box.minX, y: card.height - i.box.maxY - CGFloat(b.drop) * u * 1.6, width: i.box.width, height: i.box.height)
        func fade(_ c: CIImage) -> CIImage { a > 0.998 ? c : c.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: a), "inputGVector": CIVector(x: 0, y: a), "inputBVector": CIVector(x: 0, y: 0, z: a), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)]) }
        var out = under
        if let tip = i.tip {
            let q = tip.point(view, card), s = i.art.seat(tip, q, sides: [tip.side]), shape = i.art.shape(s.rect, s.side, q), b = shape.bounds, down = CGFloat(sunk) * u * 1.6
            /// 그림의 왼쪽 위 자리를 아래에서 잰 자리로 바꾼다.
            func put(_ c: CGImage, _ r: CGRect) -> CIImage { fade(CIImage(cgImage: c, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: r.minX, y: card.height - r.maxY - down))) }
            if let m = shape.mask(b) {
                let near = CGRect(x: b.minX, y: card.height - b.maxY - down, width: b.width, height: b.height).integral
                let glass = under.clampedToExtent().cropped(to: near.insetBy(dx: -u * 6, dy: -u * 6)).clampedToExtent().applyingGaussianBlur(sigma: u * 1.5).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: near)
                out = glass.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: put(m, b)]).composited(over: out)
            }
            if let c = shape.draw(space: space, scale: 1, dark: NoteStage.dark) { out = put(c, b).composited(over: out) }
            return put(i.image, CGRect(origin: s.rect.origin, size: i.art.box).insetBy(dx: -i.bleed, dy: -i.bleed)).composited(over: out).cropped(to: all)
        }
        if i.style == .title { out = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: Self.dim * a)).cropped(to: all).composited(over: out) }
        if let m = i.mask {
            let near = r.insetBy(dx: -u * 6, dy: -u * 6).integral
            let glass = under.clampedToExtent().cropped(to: near).clampedToExtent().applyingGaussianBlur(sigma: u * 1.5)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: r.integral)
            let dark = CIImage(color: CIColor(red: 0.09, green: 0.09, blue: 0.105, alpha: NoteStage.dark)).cropped(to: r.integral).composited(over: glass)
            let shape = fade(CIImage(cgImage: m, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY)))
            out = dark.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: shape]).composited(over: out)
        }
        return fade(CIImage(cgImage: i.image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: r.minX - i.bleed, y: r.minY - i.bleed))).composited(over: out).cropped(to: all)
    }
    /// GIF의 한 장면에 얹는다. at은 화면이 놓인 자리.
    func paint(_ t: Double, view: CGRect = .unit, at: CGRect, _ c: CGContext) {
        guard mark(t) != nil, let now = c.makeImage()?.cropping(to: CGRect(x: at.minX, y: CGFloat(c.height) - at.maxY, width: at.width, height: at.height)) else { return }
        let made = lay(t, view: view, over: CIImage(cgImage: now, options: [.colorSpace: NSNull()]))
        guard let m = context.createCGImage(made, from: CGRect(origin: .zero, size: at.size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
        c.draw(m, in: at)
    }
}
