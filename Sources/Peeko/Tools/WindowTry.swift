@testable import PeekoCore
import AVFoundation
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
        // 에이전트가 시키는 길로도 찍어 본다.
        if env["PEEKO_AGENT"] != nil {
            let on = await Agent.handle("record_start", ["window": "\(w.id)", "sound": true]); log.append("시작 \(on.body)")
            try? await Task.sleep(for: .seconds(Double(env["PEEKO_AGENT"]!) ?? 6))
            let off = await Agent.handle("record_stop", [:]); log.append("끝 \(off.body["path"] ?? off.body) \(off.body["stopped"] ?? "") \(off.body["warning"] ?? "")")
            if let p = off.body["path"] as? String { try? FileManager.default.removeItem(at: dir.appendingPathComponent("film.mov")); try? FileManager.default.copyItem(atPath: p, toPath: dir.appendingPathComponent("film.mov").path) }
            return
        }
        var o = RecordOptions(); o.countdown = 0; o.systemAudio = env["PEEKO_MUTE"] == nil; o.raw = true; o.pointer.mode = .always; o.dim = false; if env["PEEKO_SIGN"] != nil { o.style = .island }
        // 내 모습은 그린 장면으로 대신하고, 마이크는 이미 허용한 때만 켠다.
        if env["PEEKO_GUESTS"] != nil {
            let suite = "peeko-film"; UserDefaults().removePersistentDomain(forName: suite); FaceCam.defaults = UserDefaults(suiteName: suite)!
            CameraAccess.forced = true; CameraFeed.fake = { t in FaceTest.picture { c in
                c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 240, height: 270))
                c.setFillColor(CGColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1)); c.fill(CGRect(x: 240, y: 0, width: 240, height: 270))
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: t.truncatingRemainder(dividingBy: 2) * 240, y: 125, width: 20, height: 20))
            } }
            o.camera = "face"; o.keys = .shortcuts
            let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            log.append("마이크 권한 \(mic)"); if mic { o.microphone = "" }
        }
        let url = dir.appendingPathComponent("film.mov"); try? FileManager.default.removeItem(at: url)
        await Recorder.start(WindowWatch.cocoa(w.frame), on: s, options: o, url: url, window: t)
        guard let r = Recorder.current else { log.append("시작하지 못함"); return }
        let from = CACurrentMediaTime(); var was = false, typed = 0.0, signs = Set<String>()
        while Recorder.current != nil, CACurrentMediaTime() - from < (Double(env["PEEKO_SECONDS"] ?? "") ?? 30) {
            if r.away != was { was = r.away; log.append(String(format: "%.2f 숨음 %@", CACurrentMediaTime() - from, "\(was)")) }
            try? await Task.sleep(for: .milliseconds(20))
            let at = CACurrentMediaTime() - from
            if env["PEEKO_GUESTS"] != nil, at - typed > 1 { typed = at; r.overlay?.key(KeyCombo(6, .command), characters: "z") }
            // 위쪽 표시의 모습을 남긴다.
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
        // 따로 남긴 원본과 포인터 자리도 함께 본다.
        let store = RawStore.folder
        let newest = (try? FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: [.creationDateKey]))?.max { a, b in
            func made(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }; return made(a) < made(b) }
        if let newest, let d = try? Data(contentsOf: newest.appendingPathComponent("pointer.plist")), let p = try? PropertyListDecoder().decode(PointerTrack.self, from: d) {
            log.append("원본 \(newest.path)"); log += p.spots.map { String(format: "포인터 %.3f %.4f %.4f", $0.t, $0.x, $0.y) }
        }
    }
}
