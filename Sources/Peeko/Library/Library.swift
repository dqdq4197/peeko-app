import AppKit
import ImageIO
import UniformTypeIdentifiers

extension URL {
    /// 폴더의 진짜 주소. 홈 폴더를 다른 디스크로 이어 둔 Mac에서는 macOS가 폴더 안의 파일을 진짜 주소로 알려 준다.
    /// 처음부터 진짜 주소를 써야 같은 파일을 다른 파일로 보지 않는다.
    var real: URL {
        guard let p = realpath(path, nil) else { return self }
        defer { free(p) }
        return URL(fileURLWithPath: String(cString: p), isDirectory: true)
    }
}

/// 캡처 보관함. 모든 결과물은 Application Support/Peeko/media에 먼저 저장된다.
enum Library {
    /// 앱이 쓰는 폴더. 편집 정보와 원본이 여기에 있다.
    static let home: URL = folder.deletingLastPathComponent()
    static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Peeko/media", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.real
    }()

    /// 설정에서 정한 이름으로 새 파일 자리를 만든다. app을 주지 않으면 지금 쓰고 있는 앱으로 본다.
    static func newURL(_ ext: String, app: String? = nil) -> URL {
        let rule = FileRule.load(), name = rule.name(app: app ?? FileRule.frontApp, number: rule.stamp == .number ? FileRule.take() : 0)
        // 지운 이미지와 이름이 같아도 그 편집 정보가 새 이미지에 붙지 않게 한다.
        return unique(folder.appendingPathComponent("\(name).\(ext)")) { u in Project.sidecar(for: u).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    }

    static func unique(_ url: URL, taken: (URL) -> Bool = { _ in false }) -> URL {
        var candidate = url, n = 2
        while FileManager.default.fileExists(atPath: candidate.path) || taken(candidate) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent) (\(n)).\(url.pathExtension)")
            n += 1
        }
        return candidate
    }

    static func writePNG(_ image: CGImage, to url: URL, scale: CGFloat, framed: Bool = false) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CaptureError("PNG 파일을 만들 수 없습니다.") }
        let dpi = 72 * scale
        var info: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if framed { info[kCGImagePropertyPNGDictionary] = [kCGImagePropertyPNGDescription: frameNote] }
        CGImageDestinationAddImage(dest, image, info as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError("PNG 저장에 실패했습니다.") }
    }

    /// 그림자나 바탕화면을 이미 넣은 창. 편집기가 배경을 한 겹 더 입히지 않게 한다.
    private static let frameNote = "Peeko window frame"
    static func isFramed(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return ((props[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGDescription] as? String).map { $0 == frameNote || $0 == Handover.oldName + " window frame" } ?? false
    }

    /// 파일로 남기지 않고 이미지만 클립보드에 넣는다.
    static func copyImage(_ image: CGImage, scale: CGFloat, to board: NSPasteboard = .general) throws {
        let data = NSMutableData(), dpi = 72 * scale
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CaptureError("이미지를 복사할 수 없습니다.") }
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError("이미지를 복사할 수 없습니다.") }
        board.clearContents()
        guard board.setData(data as Data, forType: .png) else { throw CaptureError("클립보드에 넣지 못했습니다.") }
    }

    static func loadImage(_ url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return (image, max(1, (dpi / 72).rounded()))
    }

    static func recent(_ limit: Int = 15) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast }
        return Array(files.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
    }

    static func copyToPasteboard(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if url.pathExtension == "png", let data = try? Data(contentsOf: url) {
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            item.setString(url.absoluteString, forType: .fileURL)
            pb.writeObjects([item])
        } else {
            pb.writeObjects([url as NSURL])
        }
    }

    /// 여러 개는 파일로 넣는다. 한 개면 그림으로도 붙여넣을 수 있게 한다.
    static func copyToPasteboard(_ urls: [URL]) {
        if urls.count == 1 { copyToPasteboard(urls[0]); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    static func saveToDesktop(_ url: URL) throws -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let target = unique(desktop.appendingPathComponent(url.lastPathComponent))
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }
}
