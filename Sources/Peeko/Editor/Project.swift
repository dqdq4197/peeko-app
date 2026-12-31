import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 다시 편집할 수 있는 파일(.peeko). 가리기 전의 원본 이미지와 표시 목록을 함께 담는다.
struct Project: Codable {
    var version = 1
    var scale: CGFloat
    var png: Data
    var drawing: Drawing
    /// 배경 사진. 다른 컴퓨터에서 열어도 보이게 함께 담는다.
    var picture: Data?
    /// 넣은 이미지. 이름마다 원본 하나.
    var inserts: [String: Data]?
    /// 찍은 뒤 아직 편집하지 않았는지. 처음 여는 이미지처럼 정해 둔 배경을 입힌다.
    var untouched: Bool?

    static let ext = "peeko"
    static let type = UTType(filenameExtension: ext) ?? .data
    static func opens(_ url: URL) -> Bool { url.pathExtension == ext }

    /// 0.22까지 편집 정보를 두던 곳. PNG의 이름으로 짝을 찾았다. 지금은 `Ties`가 이어받는다.
    static let folder: URL = {
        Library.home.appendingPathComponent("projects", isDirectory: true)
    }()
    static func sidecar(for url: URL, in media: URL = Vault.inside, projects: URL = Project.folder) -> URL? {
        guard url.pathExtension == "png", url.deletingLastPathComponent().standardizedFileURL.path == media.standardizedFileURL.path else { return nil }
        return projects.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension(ext)
    }

    func write(to url: URL) throws {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        var p = self
        p.picture = drawing.backdrop == Stage.picked ? drawing.stage.picture.flatMap(PictureStore.data) : nil
        let used = drawing.marks.compactMap(\.insert)
        if !used.isEmpty {
            var all: [String: Data] = [:]
            for i in used where all[i.id] == nil {
                guard let d = i.png else { throw CaptureError(L("넣은 이미지를 담지 못했습니다.")) }
                all[i.id] = d
            }
            p.inserts = all
        }
        // 돌린 상태를 모르는 예전 Peeko가 표시를 엉뚱한 곳에 그리지 않게, 돌린 것만 번호를 올린다.
        p.version = drawing.turn == .none && drawing.marks.allSatisfy { $0.turn == .none } ? 1 : 2
        if drawing.marks.contains(where: { $0.tool == .pointer }) { p.version = 3 }   // 포인터를 모르는 예전 Peeko는 열지 못한다.
        if drawing.tilt != 0 || drawing.marks.contains(where: { ($0.patch?.tilt ?? 0) != 0 }) { p.version = 4 }   // 기울기를 모르면 표시가 어긋난다.
        try e.encode(p).write(to: url, options: .atomic)
    }
    /// 찍은 그대로 아직 고치지 않은 것인지.
    static func isUntouched(_ url: URL) -> Bool {
        struct Flag: Decodable { var untouched: Bool? }
        return (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(Flag.self, from: $0) }?.untouched == true
    }
    /// base를 주면 원본 그림을 거기서 읽는다.
    static func load(_ url: URL, base: Data? = nil) throws -> (image: CGImage, scale: CGFloat, drawing: Drawing, untouched: Bool) {
        let p = try PropertyListDecoder().decode(Project.self, from: Data(contentsOf: url))
        guard (1...4).contains(p.version) else { throw CaptureError(L("더 새로운 Peeko에서 만든 파일입니다.")) }
        guard let src = CGImageSourceCreateWithData((base ?? p.png) as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              p.scale.isFinite, var drawing = p.drawing.attached(p.inserts ?? [:]).checked(in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        else { throw CaptureError(L("파일이 손상되었습니다.")) }
        if drawing.backdrop == Stage.picked, let name = drawing.stage.picture {
            let embedded = p.picture.map { PictureStore.embed($0, as: name) } ?? false
            // 사진을 찾을 수 없으면 이미지 색으로 대신한다.
            if !embedded, PictureStore.image(name) == nil { drawing.backdrop = Stage.autoColor }
        }
        return (image, min(4, max(1, p.scale)), drawing, p.untouched ?? false)
    }
    static func png(_ image: CGImage) -> Data? { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }
}

extension Drawing {
    /// 이름만 적힌 이미지 표시에 실제 이미지를 붙인다. 이미지가 없으면 그 표시는 뺀다.
    func attached(_ files: [String: Data]) -> Drawing {
        var d = self, made: [String: Insert] = [:]
        d.marks = marks.compactMap { m in
            guard m.tool == .image || m.tool == .pointer else { return m }
            guard let id = m.insertID else { return nil }
            if made[id] == nil, let data = files[id], let i = Insert.load(data) { made[id] = Insert(id: id, image: i.image, scale: min(4, max(1, m.width))) }
            guard let i = made[id] else { return nil }
            var m = m
            m.insert = i; m.width = 1
            return m
        }
        return d
    }
    /// 파일에서 읽은 값이 그리기에 안전한지 확인하고, 범위를 벗어난 값은 고친다.
    func checked(in full: CGRect) -> Drawing? {
        func ok(_ v: CGFloat...) -> Bool { v.allSatisfy { $0.isFinite && abs($0) < 1_000_000 } }
        guard ok(dim), let stage = stage.checked(),
              marks.allSatisfy({ m in ok(m.start.x, m.start.y, m.end.x, m.end.y, m.width) && m.width > 0 && m.width < 1000 && ok(m.strength, m.bend.x, m.bend.y, m.wrap, m.tail.x, m.tail.y, m.zoom) && (0...9999).contains(m.number) && m.points.allSatisfy { ok($0.x, $0.y) } })
        else { return nil }
        var d = self
        if crop == nil, cut == nil { for i in d.marks.indices { d.marks[i].cropped = false } }
        d.stage = stage; d.dim = min(0.95, max(0, dim)); d.tone = tone.checked
        d.tilt = tilt.isFinite ? min(Tilt.most, max(-Tilt.most, tilt)) : 0
        let full = CGRect(origin: .zero, size: turn.size(full.size))
        for i in d.marks.indices {
            // 모르는 모양은 기본으로 그린다.
            if !d.marks[i].tool.variants.contains(where: { $0.value == d.marks[i].style }) { d.marks[i].style = 0 }
            if d.marks[i].weights.count != d.marks[i].points.count { d.marks[i].weights = [] }
            d.marks[i].weights = d.marks[i].weights.map { $0.isFinite ? min(Nib.thick, max(0, $0)) : 1 }
            if !(0...3).contains(d.marks[i].font) { d.marks[i].font = 0 }
            if !(0...2).contains(d.marks[i].align) { d.marks[i].align = 0 }
            d.marks[i].heft = d.marks[i].heft.flatMap { $0.isFinite ? min(1, max(-1, $0)) : nil }
            if let r = d.marks[i].patch?.rect, d.marks[i].tool != .text || !ok(r.minX, r.minY, r.width, r.height) || r.width < 1 || r.height < 1 { d.marks[i].patch = nil }
            if d.marks[i].tool == .image {
                let r = d.marks[i].part
                guard ok(r.minX, r.minY, r.width, r.height), r.minX >= -0.001, r.minY >= -0.001, r.width > 0, r.height > 0, r.maxX <= 1.001, r.maxY <= 1.001, d.marks[i].rect.width >= 1, d.marks[i].rect.height >= 1 else { return nil }
            }
            if d.marks[i].tool == .pointer {
                let h = d.marks[i].hot
                guard ok(h.x, h.y), d.marks[i].rect.width >= 1, d.marks[i].rect.height >= 1 else { return nil }
                d.marks[i].hot = CGPoint(x: min(1, max(0, h.x)), y: min(1, max(0, h.y)))
            }
            d.marks[i].zoom = min(Lens.powers.upperBound, max(Lens.powers.lowerBound, d.marks[i].zoom))
            d.marks[i].bend = CGPoint(x: min(2, max(-2, d.marks[i].bend.x)), y: min(2, max(-2, d.marks[i].bend.y)))
        }
        if let c = cut {
            guard ok(c.minX, c.minY, c.width, c.height) else { return nil }
            let r = c.intersection(full)
            guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
            d.cut = r
        }
        let inserts = d.marks.filter { $0.tool == .image }, whole = inserts.reduce(d.cut ?? full) { $0.union($1.rect) }
        guard inserts.count <= Renderer.maxInserts, inserts.isEmpty || whole.width * whole.height <= 400_000_000 else { return nil }
        if let c = crop {
            guard ok(c.minX, c.minY, c.width, c.height) else { return nil }
            let r = c.intersection(whole)
            d.crop = r.isNull || r.width < 1 || r.height < 1 ? nil : r
        }
        return d
    }
}

extension Drawing: Codable {
    /// 배경 값은 처음 만든 파일과 같은 자리에 두고, 전에 없던 값은 없어도 열 수 있게 한다.
    private enum Key: String, CodingKey { case marks, crop, dim, backdrop, solidColor, padding, corner, shadow, picture, blur, inset, balance, ratio, align, cut, fillsGaps, turn, tilt, tone }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self), base = Stage()
        self.init(marks: try c.decode([Mark].self, forKey: .marks), crop: try c.decodeIfPresent(CGRect.self, forKey: .crop),
                  stage: Stage(backdrop: try c.decodeIfPresent(Int.self, forKey: .backdrop), solidColor: try c.decode([CGFloat].self, forKey: .solidColor),
                               picture: try c.decodeIfPresent(String.self, forKey: .picture), blur: try c.decodeIfPresent(CGFloat.self, forKey: .blur) ?? base.blur,
                               padding: try c.decode(CGFloat.self, forKey: .padding), corner: try c.decode(CGFloat.self, forKey: .corner),
                               shadow: try c.decode(CGFloat.self, forKey: .shadow), inset: try c.decodeIfPresent(CGFloat.self, forKey: .inset) ?? base.inset,
                               balance: try c.decodeIfPresent(Bool.self, forKey: .balance) ?? base.balance, ratio: try c.decodeIfPresent(CGFloat.self, forKey: .ratio),
                               align: try c.decodeIfPresent(Int.self, forKey: .align) ?? base.align),
                  cut: try c.decodeIfPresent(CGRect.self, forKey: .cut), fillsGaps: try c.decodeIfPresent(Bool.self, forKey: .fillsGaps) ?? true,
                  turn: try c.decodeIfPresent(Turn.self, forKey: .turn) ?? .none, tilt: try c.decodeIfPresent(CGFloat.self, forKey: .tilt) ?? 0, dim: try c.decodeIfPresent(CGFloat.self, forKey: .dim) ?? 0.6, tone: try c.decodeIfPresent(Tone.self, forKey: .tone) ?? Tone())
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(marks, forKey: .marks); try c.encodeIfPresent(crop, forKey: .crop); try c.encode(dim, forKey: .dim)
        try c.encodeIfPresent(stage.backdrop, forKey: .backdrop); try c.encode(stage.solidColor, forKey: .solidColor)
        try c.encode(stage.padding, forKey: .padding); try c.encode(stage.corner, forKey: .corner); try c.encode(stage.shadow, forKey: .shadow)
        try c.encodeIfPresent(stage.picture, forKey: .picture); try c.encode(stage.blur, forKey: .blur); try c.encode(stage.inset, forKey: .inset)
        try c.encode(stage.balance, forKey: .balance); try c.encodeIfPresent(stage.ratio, forKey: .ratio); try c.encode(stage.align, forKey: .align)
        try c.encodeIfPresent(cut, forKey: .cut); try c.encode(fillsGaps, forKey: .fillsGaps)
        if turn != .none { try c.encode(turn, forKey: .turn) }
        if tilt != 0 { try c.encode(tilt, forKey: .tilt) }
        if !tone.plain { try c.encode(tone, forKey: .tone) }
    }
}

extension Mark: Codable {
    private enum Key: String, CodingKey { case tool, start, end, color, width, text, number, filled, points, weights, sheer, style, font, shadow, strength, bend, wrap, dash, insert, part, cropped, tail, rim, zoom, patch, patchRect, patchTilt, heft, align, turn, hot }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let rgba = try c.decode([CGFloat].self, forKey: .color)
        guard rgba.count == 4, rgba.allSatisfy(\.isFinite) else {
            throw DecodingError.dataCorruptedError(forKey: .color, in: c, debugDescription: "색은 값이 4개여야 합니다.")
        }
        self.init(tool: try c.decode(Tool.self, forKey: .tool), start: try c.decode(CGPoint.self, forKey: .start), end: try c.decode(CGPoint.self, forKey: .end),
                  color: CGColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3]), width: try c.decode(CGFloat.self, forKey: .width),
                  text: try c.decode(String.self, forKey: .text), number: try c.decode(Int.self, forKey: .number),
                  filled: try c.decode(Bool.self, forKey: .filled), points: try c.decode([CGPoint].self, forKey: .points),
                  style: try c.decodeIfPresent(Int.self, forKey: .style) ?? 0, font: try c.decodeIfPresent(Int.self, forKey: .font) ?? 0,
                  shadow: try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? false, strength: try c.decodeIfPresent(CGFloat.self, forKey: .strength) ?? 0,
                  bend: try c.decodeIfPresent(CGPoint.self, forKey: .bend) ?? .zero, wrap: try c.decodeIfPresent(CGFloat.self, forKey: .wrap) ?? 0)
        insertID = try c.decodeIfPresent(String.self, forKey: .insert)
        dash = try c.decodeIfPresent(Bool.self, forKey: .dash) ?? false
        sheer = try c.decodeIfPresent(Bool.self, forKey: .sheer) ?? false
        weights = try c.decodeIfPresent([CGFloat].self, forKey: .weights) ?? []
        rim = try c.decodeIfPresent(Bool.self, forKey: .rim) ?? false
        zoom = try c.decodeIfPresent(CGFloat.self, forKey: .zoom) ?? 2
        tail = try c.decodeIfPresent(CGPoint.self, forKey: .tail) ?? .zero
        part = try c.decodeIfPresent(CGRect.self, forKey: .part) ?? part
        turn = try c.decodeIfPresent(Turn.self, forKey: .turn) ?? .none
        hot = try c.decodeIfPresent(CGPoint.self, forKey: .hot) ?? hot
        heft = try c.decodeIfPresent(CGFloat.self, forKey: .heft)
        align = try c.decodeIfPresent(Int.self, forKey: .align) ?? 0
        if let rect = try c.decodeIfPresent(CGRect.self, forKey: .patchRect), let data = try c.decodeIfPresent(Data.self, forKey: .patch), let i = NSBitmapImageRep(data: data)?.cgImage { patch = Patch(rect: rect, image: i, tilt: (try c.decodeIfPresent(CGFloat.self, forKey: .patchTilt)).flatMap { $0.isFinite ? $0 : nil } ?? 0) }
        cropped = try c.decodeIfPresent(Bool.self, forKey: .cropped) ?? true   // 예전 파일. 자른 적이 없으면 열 때 푼다
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        let s = NSColor(cgColor: color)?.usingColorSpace(.sRGB) ?? .red
        try c.encode([s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent], forKey: .color)
        try c.encode(tool, forKey: .tool); try c.encode(start, forKey: .start); try c.encode(end, forKey: .end)
        try c.encode(width, forKey: .width); try c.encode(text, forKey: .text); try c.encode(number, forKey: .number)
        try c.encode(filled, forKey: .filled); try c.encode(points, forKey: .points)
        try c.encode(style, forKey: .style); try c.encode(font, forKey: .font); try c.encode(shadow, forKey: .shadow)
        try c.encode(strength, forKey: .strength); try c.encode(bend, forKey: .bend); try c.encode(wrap, forKey: .wrap); try c.encode(cropped, forKey: .cropped)
        if tail != .zero { try c.encode(tail, forKey: .tail) }
        if dash { try c.encode(dash, forKey: .dash) }
        if sheer { try c.encode(sheer, forKey: .sheer) }
        if !weights.isEmpty { try c.encode(weights, forKey: .weights) }
        if rim { try c.encode(rim, forKey: .rim) }
        if isLens { try c.encode(zoom, forKey: .zoom) }
        if tool == .pointer { try c.encode(hot, forKey: .hot) }
        try c.encodeIfPresent(heft, forKey: .heft)
        if align != 0 { try c.encode(align, forKey: .align) }
        if let patch {
            guard let data = patch.png else { throw CaptureError(L("고친 글자의 바탕을 담지 못했습니다.")) }
            try c.encode(patch.rect, forKey: .patchRect); try c.encode(data, forKey: .patch)
            if patch.tilt != 0 { try c.encode(patch.tilt, forKey: .patchTilt) }
        }
        if let insert {   // 배율은 이 도구에서 쓰지 않는 굵기 자리에 적는다.
            try c.encode(insert.id, forKey: .insert); try c.encode(part, forKey: .part); try c.encode(insert.scale, forKey: .width)
            if turn != .none { try c.encode(turn, forKey: .turn) }
        }
    }
}
