import AppKit
import CoreImage.CIFilterBuiltins

enum OCRTest {
    /// 글과 QR이 함께 있는 그림
    private static func page(_ payload: String, lines: [String]) -> CGImage {
        let c = CGContext(data: nil, width: 1000, height: 420, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1000, height: 420))
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(payload.utf8)
        let q = f.outputImage!
        c.interpolationQuality = .none
        c.draw(CIContext().createCGImage(q, from: q.extent)!, in: CGRect(x: 640, y: 60, width: 300, height: 300))
        for (i, t) in lines.enumerated() {
            Renderer.paint(Mark(tool: .text, start: CGPoint(x: 40, y: 260 - i * 90), end: .zero, color: CGColor(gray: 0, alpha: 1), width: 7, text: t), in: c)
        }
        return c.makeImage()!
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let link = "https://example.com/a?b=1", image = page(link, lines: ["Scan the code", "to open the page"])
        let found = (try? await OCR.read(image)) ?? .init()
        check("QR과 글 함께 읽기", found.codes == [link] && found.lines == ["Scan the code", "to open the page"], "\(found)")
        check("줄바꿈 없이 잇기", found.text(breaks: false) == link + " Scan the code to open the page" && found.text(breaks: true).split(separator: "\n").count == 3, found.text(breaks: false))
        let cases: [([String], String)] = [(["화면이 좁아", "줄이 나뉜 글"], "화면이 좁아 줄이 나뉜 글"), (["an exam-", "ple of wrapping"], "an example of wrapping"),
            (["2020 -", "2026"], "2020 - 2026"), (["日本語の文", "章です"], "日本語の文章です"), (["  a ", "", "B"], "a B"), ([], "")]
        let bad = cases.filter { OCR.flow($0.0) != $0.1 }
        check("줄 잇는 규칙", bad.isEmpty, "\(bad.map { OCR.flow($0.0) })")
        let odd = OCR.Found(codes: ["WIFI:S:home;P:1234;;", "file:///etc/hosts", "javascript:alert(1)", "tel:0212345678", "그냥 글", "HTTPS://Example.com"])
        check("웹 주소만 열 수 있음", odd.links.map(\.absoluteString) == ["HTTPS://Example.com"], "\(odd.links)")
        await prompt(link: URL(string: link)!, live: false, dir: dir, check: check)
    }
    @MainActor static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        await prompt(link: URL(string: "https://example.com/a/fairly/long/path?with=query&and=more")!, live: true, dir: dir) { lines.append("\($1 ? "PASS" : "FAIL")  \($0)  \($2)") }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("ocr.txt"), atomically: true, encoding: .utf8)
    }
    @MainActor private static func prompt(link: URL, live: Bool, dir: URL, check: (String, Bool, String) -> Void) async {
        var opened: [URL] = []
        LinkPrompt.show([link]) { opened.append($0) }
        try? await Task.sleep(for: .milliseconds(500))
        guard let p = LinkPrompt.panel else { check("QR 링크 알림", false, ""); return }
        check("QR 링크 알림", p.isVisible && p.alphaValue == 1 && opened.isEmpty && !p.isKeyWindow, "\(p.frame.size)")
        guard live else { LinkPrompt.close(); return }
        let id = CGWindowID(p.windowNumber), screen = NSScreen.screens.first { $0.frame.intersects(p.frame) }!
        Capture.visibleWindows.insert(id)
        if let content = try? await Capture.content(), let i = try? await Capture.image(of: screen, rect: p.frame.insetBy(dx: -16, dy: -16), content: content) {
            try? Library.writePNG(i, to: dir.appendingPathComponent("link.png"), scale: 1)
        }
        Capture.visibleWindows.remove(id)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: p.frame.width - 60, y: 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        try? await Task.sleep(for: .milliseconds(500))
        check("눌러야 열리고 알림이 닫힘", opened == [link] && LinkPrompt.panel == nil && !p.isVisible, "\(opened)")
        LinkPrompt.show([link]) { opened.append($0) }
        // 실제 마우스가 알림 위에 있으면 일부러 닫지 않는다.
        var over = false
        for _ in 0..<87 {
            try? await Task.sleep(for: .milliseconds(100))
            if let f = LinkPrompt.panel?.frame, f.contains(NSEvent.mouseLocation) { over = true }
        }
        check("그냥 두면 사라짐", (LinkPrompt.panel == nil) != over && opened.count == 1, "마우스가 위에 있었음 \(over), 닫힘 \(LinkPrompt.panel == nil), 마우스 \(NSEvent.mouseLocation)")
    }
}
