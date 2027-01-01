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

/// 캡처 보관함. 모든 결과물은 고른 폴더나 Application Support/Peeko/media에 먼저 저장된다.
enum Library {
    /// 점검이 쓰는 폴더. 맨 먼저 정해 두면 기록, 편집 정보, 음악까지 모두 여기로 가고 사용자의 것은 건드리지 않는다.
    nonisolated(unsafe) static var apart: URL?
    /// 앱이 쓰는 폴더. 편집 정보와 원본이 여기에 있다.
    static let home: URL = {
        if let apart { try? FileManager.default.createDirectory(at: apart, withIntermediateDirectories: true); return apart.real }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Peeko", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.real
    }()
    /// 새로 찍은 것을 두는 곳. 설정에서 고른 폴더이거나 Peeko 안이다.
    static var folder: URL { Vault.folder }

    /// 설정에서 정한 이름으로 새 파일 자리를 만든다. app을 주지 않으면 지금 쓰고 있는 앱으로 본다.
    static var freshName: String { let rule = FileRule.load(); return rule.name(app: FileRule.frontApp, number: rule.stamp == .number ? FileRule.take() : 0) }
    static func newURL(_ ext: String, app: String? = nil) -> URL {
        let rule = FileRule.load(), name = rule.name(app: app ?? FileRule.frontApp, number: rule.stamp == .number ? FileRule.take() : 0)
        // 지운 이미지와 이름이 같아도 그 편집 정보가 새 이미지에 붙지 않게 한다.
        return Vault.claim(unique(folder.appendingPathComponent("\(name).\(ext)")) { u in Project.sidecar(for: u).map { FileManager.default.fileExists(atPath: $0.path) } ?? false })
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
        else { throw CaptureError(L("PNG 파일을 만들 수 없습니다.")) }
        let dpi = 72 * scale
        var info: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if framed { info[kCGImagePropertyPNGDictionary] = [kCGImagePropertyPNGDescription: frameNote] }
        CGImageDestinationAddImage(dest, image, info as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError(L("PNG 저장에 실패했습니다.")) }
    }

    /// 그림자나 바탕화면을 이미 넣은 창. 편집기가 배경을 한 겹 더 입히지 않게 한다.
    private static let frameNote = "Peeko window frame"
    static func isFramed(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return ((props[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGDescription] as? String) == frameNote
    }

    /// 파일로 남기지 않고 이미지만 클립보드에 넣는다.
    static func copyImage(_ image: CGImage, scale: CGFloat, to board: NSPasteboard = .general) throws {
        let data = NSMutableData(), dpi = 72 * scale
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CaptureError(L("이미지를 복사할 수 없습니다.")) }
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError(L("이미지를 복사할 수 없습니다.")) }
        board.clearContents()
        guard board.setData(data as Data, forType: .png) else { throw CaptureError(L("클립보드에 넣지 못했습니다.")) }
    }

    static func loadImage(_ url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        // 휴대폰 사진은 누운 채 저장하고 바로 세울 방향을 따로 적어 둔다.
        let turned = (props?[kCGImagePropertyOrientation] as? Int ?? 1) == 1 ? raw : CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(raw.width, raw.height)] as CFDictionary) ?? raw
        return (plain(turned), dpi.isFinite ? min(4, max(1, (dpi / 72).rounded())) : 1)
    }
    /// 인쇄용 색(CMYK), 흑백, 색을 표로 적은 그림은 편집기가 다루는 색으로 바꾼다.
    private static func plain(_ image: CGImage) -> CGImage {
        guard image.colorSpace?.model != .rgb, let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    static func recent(_ limit: Int = 15) -> [URL] {
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return Array(Vault.items().map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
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

    /// '저장'을 누르면 두는 곳. 폴더를 골랐으면 그 폴더이고, 아니면 데스크탑이다.
    static var shelfName: String { Vault.isSet ? L("보관함") : L("데스크탑") }
    static var shelf: URL { Vault.isSet ? folder : desk }
    /// 점검할 때만 바꾼다.
    static var desk = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    /// shelf에 쓴다. 폴더가 없거나 막혀 있으면 macOS의 말 대신 어느 폴더의 문제인지 알린다.
    static func put<T>(_ write: () throws -> T) throws -> T {
        do { return try write() } catch { throw ShelfProblem(error) ?? error }
    }
    /// 저장하지 못한 까닭을 알린다. 둘 곳이 문제이면 다른 곳을 고를 수 있게 한다.
    @MainActor static func failed(_ error: Error, _ words: String? = nil) {
        guard let p = error as? ShelfProblem else { HUD.show(words ?? error.localizedDescription); return }
        let a = NSAlert()
        a.messageText = p.title; a.informativeText = p.advice
        a.addButton(withTitle: L("폴더 고르기…")); a.addButton(withTitle: L("취소"))
        Task { if await VaultKeeper.ask(a) == .alertFirstButtonReturn { VaultKeeper.shared.pick() } }
    }
    /// 보관함을 고른 뒤에는 찍은 것이 이미 거기에 있으므로 한 벌 더 만들지 않는다.
    static func keep(_ url: URL) throws -> URL {
        Ties.keep(url)
        if Vault.isSet, Vault.owns(url) { return url }
        let target = unique(shelf.appendingPathComponent(url.lastPathComponent))
        if Vault.isSet { Vault.claim(target) }
        try put { try FileManager.default.copyItem(at: url, to: target) }
        // 보관함의 것을 지워도 꺼내 둔 완성본에서 이어 편집할 수 있게 따로 적는다.
        if url.pathExtension == "mov", Ties.find(url)?.card.from != nil { _ = try? Ties.make(target) }
        return target
    }
}

/// '저장'이 두는 폴더에 쓰지 못하는 까닭.
struct ShelfProblem: LocalizedError {
    /// 폴더가 없다. 폴더는 있는데 쓸 수 없다.
    enum Kind { case gone, locked }
    let kind: Kind, folder: URL
    init?(_ error: Error, folder: URL = Library.shelf) {
        self.folder = folder
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &dir), dir.boolValue else { kind = .gone; return }
        let e = error as NSError
        guard e.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(e.code) else { return nil }
        kind = .locked
    }
    private var name: String { FileManager.default.displayName(atPath: folder.path) }
    var title: String { kind == .gone ? L("저장할 폴더를 찾지 못했습니다") : L("저장할 폴더에 쓸 수 없습니다") }
    var advice: String {
        let at = (folder.path as NSString).abbreviatingWithTildeInPath
        return kind == .gone ? L("'\(name)' 폴더가 없습니다(\(at)). 찍은 것을 둘 다른 폴더를 고른 뒤 다시 저장하세요.")
            : L("'\(name)' 폴더를 macOS가 막고 있습니다(\(at)). 시스템 설정의 개인정보 보호 및 보안에서 허용하거나, 다른 폴더를 고른 뒤 다시 저장하세요.")
    }
    var errorDescription: String? { title }
}
