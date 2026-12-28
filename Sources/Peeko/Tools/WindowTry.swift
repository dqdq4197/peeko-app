@testable import PeekoCore
import AppKit

/// 창 하나를 따라가며 실제로 녹화해 본다: open Peeko.app --args --window-film <폴더>
/// 대상 창은 PEEKO_FACE로 정한 다른 프로그램이 띄우고, 스스로 옮기고 숨기고 닫는다. 창이 닫히면 녹화도 끝난다.
@MainActor
enum WindowTry {
    static func run(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log: [String] = []
        defer { try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        let env = ProcessInfo.processInfo.environment, how = NSWorkspace.OpenConfiguration()
        how.arguments = (env["PEEKO_FACE_ARGS"] ?? "story").split(separator: " ").map(String.init); how.createsNewApplicationInstance = true; how.activates = false
        // 우리가 바로 켜면 소리까지 우리 앱의 것으로 묶이므로 macOS에 맡겨 켠다.
        guard let p = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: env["PEEKO_FACE"] ?? ""), configuration: how) else { log.append("대상을 켜지 못함"); return }
        defer { p.terminate() }
        try? await Task.sleep(for: .milliseconds(Int(env["PEEKO_WARM"] ?? "") ?? 1000))
        guard let w = SeenWindow.all().filter({ $0.pid == p.processIdentifier && $0.layer == 0 && $0.shown }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              let t = FilmTarget.of(w.id), let s = NSScreen.main else { log.append("대상 창을 찾지 못함"); return }
        var o = RecordOptions(); o.countdown = 0; o.systemAudio = env["PEEKO_MUTE"] == nil; o.raw = true; o.pointer.mode = .always; o.dim = false; if env["PEEKO_SIGN"] != nil { o.style = .island }
        let url = dir.appendingPathComponent("film.mov"); try? FileManager.default.removeItem(at: url)
        await Recorder.start(WindowWatch.cocoa(w.frame), on: s, options: o, url: url, window: t)
        guard let r = Recorder.current else { log.append("시작하지 못함"); return }
        let from = CACurrentMediaTime(); var was = false, signs = Set<String>()
        while Recorder.current != nil, CACurrentMediaTime() - from < (Double(env["PEEKO_SECONDS"] ?? "") ?? 30) {
            if r.away != was { was = r.away; log.append(String(format: "%.2f 숨음 %@", CACurrentMediaTime() - from, "\(was)")) }
            try? await Task.sleep(for: .milliseconds(20))
            // 위쪽 표시의 모습을 남긴다.
            let at = CACurrentMediaTime() - from
            if env["PEEKO_SIGN"] != nil, let i = Island.showing(r), let p = i.panel, let name = r.away ? "away" : at > 5 ? "small" : at > 1 ? "open" : nil, !signs.contains(name) {
                signs.insert(name); try? await Task.sleep(for: .milliseconds(700))
                Capture.visibleWindows.insert(CGWindowID(p.windowNumber))
                if let shot = try? await Capture.image(of: s, rect: i.area.insetBy(dx: -12, dy: -8)) { try? Library.writePNG(shot, to: dir.appendingPathComponent("sign-\(name).png"), scale: 1) }
                Capture.visibleWindows.remove(CGWindowID(p.windowNumber))
            }
        }
        log.append(String(format: "%.2f 끝 %@", CACurrentMediaTime() - from, Recorder.current == nil ? "저절로" : "시간이 다 됨"))
        await Recorder.current?.stop()
        try? await Task.sleep(for: .milliseconds(1500))
    }
}
