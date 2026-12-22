import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 다시 편집할 수 있는 파일(.softshot). 가리기 전의 원본 이미지와 표시 목록을 함께 담는다.
struct Project: Codable {
    var version = 1
    var scale: CGFloat
    var png: Data
    var drawing: Drawing

    static let type = UTType(filenameExtension: "softshot") ?? .data

    /// 편집해서 보관함에 저장한 PNG마다 짝이 되는 파일을 둔다. 캡처 기록이나 카드에서 다시 열면 이어서 편집한다.
    static let folder: URL = {
        let url = Library.folder.deletingLastPathComponent().appendingPathComponent("projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static func sidecar(for url: URL, in media: URL = Library.folder, projects: URL = Project.folder) -> URL? {
        guard url.pathExtension == "png", url.deletingLastPathComponent().standardizedFileURL.path == media.standardizedFileURL.path else { return nil }
        return projects.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("softshot")
    }

    func write(to url: URL) throws {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        try e.encode(self).write(to: url, options: .atomic)
    }
    static func load(_ url: URL) throws -> (image: CGImage, scale: CGFloat, drawing: Drawing) {
        let p = try PropertyListDecoder().decode(Project.self, from: Data(contentsOf: url))
        guard p.version == 1 else { throw CaptureError("더 새로운 Softshot에서 만든 파일입니다.") }
        guard let src = CGImageSourceCreateWithData(p.png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              p.scale.isFinite, let drawing = p.drawing.checked(in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        else { throw CaptureError("파일이 손상되었습니다.") }
        return (image, min(4, max(1, p.scale)), drawing)
    }
    static func png(_ image: CGImage) -> Data? { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }
}

extension Drawing {
    /// 파일에서 읽은 값이 그리기에 안전한지 확인하고, 범위를 벗어난 값은 고친다.
    func checked(in full: CGRect) -> Drawing? {
        func ok(_ v: CGFloat...) -> Bool { v.allSatisfy { $0.isFinite && abs($0) < 1_000_000 } }
        guard ok(padding, corner, shadow, dim), solidColor.count == 4, solidColor.allSatisfy({ ok($0) }),
              marks.allSatisfy({ m in ok(m.start.x, m.start.y, m.end.x, m.end.y, m.width) && m.width > 0 && m.width < 1000 && ok(m.strength, m.bend.x, m.bend.y, m.wrap) && (0...9999).contains(m.number) && m.points.allSatisfy { ok($0.x, $0.y) } })
        else { return nil }
        var d = self
        d.padding = min(0.3, max(0, padding)); d.corner = min(0.5, max(0, corner)); d.shadow = min(1, max(0, shadow)); d.dim = min(0.95, max(0, dim))
        for i in d.marks.indices {
            // 모르는 모양은 기본으로 그린다.
            if !d.marks[i].tool.variants.contains(where: { $0.value == d.marks[i].style }) { d.marks[i].style = 0 }
            if !(0...2).contains(d.marks[i].font) { d.marks[i].font = 0 }
            d.marks[i].bend = CGPoint(x: min(2, max(-2, d.marks[i].bend.x)), y: min(2, max(-2, d.marks[i].bend.y)))
        }
        if let b = backdrop, b != Self.solid, !Self.backdrops.indices.contains(b) { d.backdrop = nil }
        if let c = crop {
            guard ok(c.minX, c.minY, c.width, c.height) else { return nil }
            let r = c.intersection(full)
            d.crop = r.isNull || r.width < 1 || r.height < 1 ? nil : r
        }
        return d
    }
}

extension Drawing {
    /// 전에 저장한 파일에는 없는 값이 있어도 열 수 있게 한다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(marks: try c.decode([Mark].self, forKey: .marks), crop: try c.decodeIfPresent(CGRect.self, forKey: .crop),
                  backdrop: try c.decodeIfPresent(Int.self, forKey: .backdrop), solidColor: try c.decode([CGFloat].self, forKey: .solidColor),
                  padding: try c.decode(CGFloat.self, forKey: .padding), corner: try c.decode(CGFloat.self, forKey: .corner),
                  shadow: try c.decode(CGFloat.self, forKey: .shadow), dim: try c.decodeIfPresent(CGFloat.self, forKey: .dim) ?? 0.6)
    }
}

extension Mark: Codable {
    private enum Key: String, CodingKey { case tool, start, end, color, width, text, number, filled, points, style, font, shadow, strength, bend, wrap }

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
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        let s = NSColor(cgColor: color)?.usingColorSpace(.sRGB) ?? .red
        try c.encode([s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent], forKey: .color)
        try c.encode(tool, forKey: .tool); try c.encode(start, forKey: .start); try c.encode(end, forKey: .end)
        try c.encode(width, forKey: .width); try c.encode(text, forKey: .text); try c.encode(number, forKey: .number)
        try c.encode(filled, forKey: .filled); try c.encode(points, forKey: .points)
        try c.encode(style, forKey: .style); try c.encode(font, forKey: .font); try c.encode(shadow, forKey: .shadow)
        try c.encode(strength, forKey: .strength); try c.encode(bend, forKey: .bend); try c.encode(wrap, forKey: .wrap)
    }
}
