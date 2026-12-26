@testable import PeekoCore
import AppKit

/// 사용자의 클립보드 대신 따로 만든 것으로 확인한다.
@MainActor
enum ClipboardTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let board = NSPasteboard(name: .init("peeko-test-\(getpid())")), work = dir.appendingPathComponent("clip", isDirectory: true)
        defer { board.releaseGlobally() }
        try? FileManager.default.removeItem(at: work)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var made = 0
        func next() -> URL { made += 1; return work.appendingPathComponent("\(made).png") }
        func open() -> URL? { (try? ClipboardImage.file(board, make: next)) ?? nil }

        try? Library.copyImage(image, scale: 2, to: board)
        let a = open(), again = open(), got = a.flatMap(Library.loadImage)
        check("복사한 이미지 편집", ClipboardImage.available(board) && got?.image.width == image.width && got?.image.height == image.height && got?.scale == 2, "\(got?.image.width ?? 0) × \(got?.image.height ?? 0)")
        check("같은 이미지는 파일을 또 만들지 않음", again == a && made == 1, "\(made)")
        try? Library.copyImage(image, scale: 1, to: board)
        check("새로 복사하면 새 파일", open() != a && made == 2, "")

        board.clearContents(); board.setData(NSBitmapImageRep(cgImage: image).tiffRepresentation!, forType: .tiff)
        check("다른 앱이 복사한 TIFF", open().flatMap(Library.loadImage)?.image.width == image.width, "")

        let pic = work.appendingPathComponent("photo.png"), text = work.appendingPathComponent("memo.txt")
        try? Library.writePNG(image, to: pic, scale: 1); try? Data("글".utf8).write(to: text)
        board.clearContents(); board.writeObjects([pic as NSURL])
        let n = made
        check("복사한 이미지 파일은 그 파일을 엶", open()?.lastPathComponent == "photo.png" && made == n, "")
        let item = NSPasteboardItem()
        item.setString(text.absoluteString, forType: .fileURL); item.setData(NSBitmapImageRep(cgImage: image).tiffRepresentation!, forType: .tiff)
        board.clearContents(); board.writeObjects([item])
        check("문서의 아이콘은 열지 않음", ClipboardImage.find(board) == nil && open() == nil, "")
        board.clearContents(); board.setString("글", forType: .string)
        check("글만 있으면 이미지 없음", !ClipboardImage.available(board) && open() == nil, "")
    }
}
