import AppKit
import SwiftUI

/// 실제 보관함 대신 임시 폴더로 기록 창을 확인한다.
@MainActor
enum HistoryTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let folder = dir.appendingPathComponent("history-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        func add(_ name: String, daysAgo: Double, from source: String? = nil) {
            let u = folder.appendingPathComponent(name)
            if let source { try? FileManager.default.copyItem(at: dir.appendingPathComponent(source), to: u) } else { try? Library.writePNG(image, to: u, scale: 1) }
            try? FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: u.path)
        }
        add("a.png", daysAgo: 0); add("b.png", daysAgo: 1); add("c.mov", daysAgo: 0.00001, from: "movie.mov")
        add("d.gif", daysAgo: 400, from: "movie.gif")
        try? Data("x".utf8).write(to: folder.appendingPathComponent("note.txt"))

        let model = HistoryModel(folder: folder)
        let s = model.sections(now: now)
        check("기록 날짜 묶음", s.map(\.items.count) == [2, 1, 1] && s[0].title == "오늘" && s[1].title == "어제" && s[2].title.contains("년"),
              s.map(\.title).joined(separator: ", "))
        model.kind = .image; let images = model.sections().flatMap(\.items).count
        model.kind = .movie; let movies = model.sections().flatMap(\.items).count
        model.kind = .all
        check("기록 종류 거르기", images == 2 && movies == 2, "이미지 \(images), 동영상 \(movies)")
        var small = true
        for i in model.items {
            guard let t = await Thumbnails.load(i.url) else { small = false; continue }
            small = small && max(t.size.width, t.size.height) <= 480
        }
        check("기록 썸네일", small, "")
        add("e.png", daysAgo: 0)
        try? await Task.sleep(for: .milliseconds(700))
        check("새 캡처 자동 반영", model.items.count == 5, "\(model.items.count)개")

        let host = NSHostingView(rootView: HistoryView(model: model))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 860, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        for mode in ["light", "dark"] {
            w.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            try? await Task.sleep(for: .milliseconds(400))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let c = rep.colorAt(x: rep.pixelsWide - 30, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)?.redComponent ?? -1
            check("기록 창 \(mode)", mode == "dark" ? c < 0.35 : c > 0.75, String(format: "배경 %.2f", c))
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("history-\(mode).png"))
        }
        w.close()
    }
}
