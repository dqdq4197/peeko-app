import AppKit
import UniformTypeIdentifiers

/// 클립보드에 있는 이미지를 찾아 편집기로 넘긴다.
@MainActor
enum ClipboardImage {
    enum Found { case files([URL]), data(Data) }
    private static let types: [NSPasteboard.PasteboardType] = [.png, .init(UTType.heic.identifier), .init(UTType.jpeg.identifier), .tiff]

    /// 파일을 복사했으면 그 파일을, 아니면 이미지 내용을 쓴다.
    static func find(_ board: NSPasteboard = .general) -> Found? {
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
        if !urls.isEmpty {
            let good = urls.filter { ($0.pathExtension == "softshot") || UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            // 문서를 복사하면 그 아이콘이 이미지로 함께 들어 있다. 그것을 열지는 않는다.
            return good.isEmpty ? nil : .files(good)
        }
        for t in types { if let d = board.data(forType: t) { return .data(d) } }
        return nil
    }
    /// 내용을 읽지 않고 있는지만 본다.
    static func available(_ board: NSPasteboard = .general) -> Bool { board.availableType(from: types + [.fileURL]) != nil }

    /// 같은 이미지를 다시 열 때 파일을 또 만들지 않는다.
    private static var last: (change: Int, url: URL)?
    /// 편집할 파일. 이미지 내용이면 보관함에 먼저 저장한다.
    static func file(_ board: NSPasteboard = .general, make: () -> URL = { Library.newURL("png") }) throws -> URL? {
        switch find(board) {
        case nil: return nil
        case let .files(urls): return urls[0]
        case let .data(d):
            if let l = last, l.change == board.changeCount, FileManager.default.fileExists(atPath: l.url.path) { return l.url }
            guard let i = Insert.load(d) else { throw CaptureError("클립보드의 이미지를 읽을 수 없습니다.") }
            let url = make()
            try Library.writePNG(i.image, to: url, scale: i.scale)
            last = (board.changeCount, url)
            return url
        }
    }
    static func edit() {
        do {
            guard let url = try file() else { HUD.show("클립보드에 이미지가 없습니다"); return }
            AnnotateWindow.open(url)
        } catch { HUD.show(error.localizedDescription) }
    }
}
