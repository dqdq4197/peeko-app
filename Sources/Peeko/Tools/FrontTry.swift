@testable import PeekoCore
import AppKit

/// 다른 앱을 쓰는 동안 연 창이 맨 위에 보이는지: open -g Peeko.app --args --front-test <폴더>
/// macOS가 앞을 내줄 때와 거절할 때를 모두 본다.
@MainActor
enum FrontTry {
    /// 이 창보다 위에 있는 다른 앱의 보통 창. macOS가 묻는 창은 늘 더 위에 있어 세지 않는다.
    private static func over(_ w: NSWindow) -> [String] {
        var out: [String] = []
        for i in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            if i[kCGWindowNumber as String] as? Int == w.windowNumber { return out }
            let n = i[kCGWindowOwnerName as String] as? String ?? "?"; if i[kCGWindowLayer as String] as? Int == 0, n != "WindowManager" { out.append(n) }
        }
        return ["화면에 없음"]
    }
    static func run(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ n: String, _ ok: Bool, _ s: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(n)  \(s)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("front.txt"), atomically: true, encoding: .utf8) }
        func now() -> String { "앞 앱 \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")" }
        let mine = NSWorkspace.shared.frontmostApplication
        for (name, refused) in [("거절당할 때", true), ("내줄 때", false)] {
            if refused { AppWindows.urge = { NSApp.activate() } } else { AppWindows.urge = { NSApp.activate(ignoringOtherApps: true) } }
            try? await Task.sleep(for: .seconds(0.6))
            func modal(_ what: String, _ run: () -> Void) {
                var o: [String] = ["안 나옴"], where_ = ""
                let t = Timer(timeInterval: 1, repeats: false) { _ in MainActor.assumeIsolated { if let m = NSApp.modalWindow { o = over(m); where_ = "층 \(m.level.rawValue), \(now())" }; NSApp.abortModal() } }
                RunLoop.main.add(t, forMode: .common); run(); check("\(name) \(what)", o.isEmpty, "\(where_) \(o)")
            }
            modal("알림") { let a = NSAlert(); a.messageText = "Peeko 시험 알림"; _ = AppWindows.ask(a) }
            modal("파일 고르기") { _ = AppWindows.ask(NSOpenPanel()) }
            let w = NSWindow(contentRect: CGRect(x: 500, y: 400, width: 380, height: 170), styleMask: [.titled, .closable], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.title = "Peeko 시험 창"
            AppWindows.present(w); try? await Task.sleep(for: .seconds(0.7)); let o = over(w)
            check("\(name) 창", o.isEmpty, "\(now()) \(o)")
            mine?.activate(from: .current); mine?.activate(); try? await Task.sleep(for: .seconds(0.5))
            check("\(name) 다른 앱으로 가면 계속 위에 있지 않음", w.level == .normal, now())
            w.close(); AppWindows.closed(w)
        }
    }
}
