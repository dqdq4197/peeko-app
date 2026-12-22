import AVFoundation
import AppKit

/// 실제로 화면 일부를 녹화해 클릭과 키 표시가 영상에 들어가는지, 다시 녹화가 되는지 확인한다.
/// 화면 기록 권한이 필요하므로 앱으로 실행한다: open build/Softshot.app --args --record-test <폴더>
@MainActor
enum RecordTest {
    nonisolated static func captions(check: (String, Bool, String) -> Void) {
        let undo = KeyCombo(6, .command)
        var c = KeyCaption(mode: .shortcuts)
        let a = [c.add(undo, characters: "z", at: 0), c.add(undo, characters: "z", at: 0.5), c.add(undo, characters: "z", at: 5), c.add(KeyCombo(0, []), characters: "a", at: 6)]
        check("키 표시: 단축키만", a == ["⌘Z", "⌘Z ×2", "⌘Z", nil], "\(a)")
        var all = KeyCaption(mode: .all)
        let b = [all.add(KeyCombo(0, []), characters: "a", at: 0), all.add(KeyCombo(1, .shift), characters: "S", at: 0.3),
                 all.add(KeyCombo(36, []), characters: "\r", at: 0.6), all.add(KeyCombo(0, []), characters: "a", at: 9)]
        check("키 표시: 모든 키", b == ["a", "aS", "aS↩", "a"], "\(b)")
        var off = KeyCaption(mode: .off)
        check("키 표시: 끔", off.add(undo, characters: "z", at: 0) == nil, "")
    }

    static func run(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        defer { try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record.txt"), atomically: true, encoding: .utf8) }
        let screen = NSScreen.main!, f = screen.visibleFrame
        let rect = CGRect(x: f.midX - 200, y: f.midY - 150, width: 400, height: 300)
        let url = dir.appendingPathComponent("record.mov")
        try? FileManager.default.removeItem(at: url)
        let options = RecordOptions(countdown: 1, clicks: true, keys: .all, dim: true)

        await Recorder.start(rect, on: screen, options: options, url: url)
        guard let first = Recorder.current, first.ready else { check("녹화 시작", false, ""); return }
        check("카운트다운 뒤 녹화 시작", true, "")
        try? await Task.sleep(for: .seconds(1.5))
        await first.discard(restart: true)
        guard let r = Recorder.current, r !== first, r.ready, let overlay = r.overlay else { check("다시 녹화", false, ""); return }
        try? await Task.sleep(for: .milliseconds(500))
        overlay.down(at: CGPoint(x: rect.minX + 100, y: rect.minY + 200))
        overlay.key(KeyCombo(6, .command), characters: "z")
        try? await Task.sleep(for: .milliseconds(800))
        overlay.up()
        try? await Task.sleep(for: .milliseconds(1200))
        await r.stop()
        do {
            let asset = AVURLAsset(url: url), seconds = try await asset.load(.duration).seconds
            check("다시 녹화한 길이", seconds > 2 && seconds < 4, String(format: "%.2f초", seconds))
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            func frame(_ t: Double) async throws -> CGImage { try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
            let before = try await frame(0.1), during = try await frame(1.0), after = try await frame(seconds - 0.1)
            try? Library.writePNG(during, to: dir.appendingPathComponent("record-frame.png"), scale: 1)
            let k = during.width / 400
            // 고리의 테두리(반지름 20)와 키 상자 안쪽.
            let ring = [before, during, after].map { EditorTest.pixel($0, 120 * k, 200 * k) }
            func yellow(_ p: [UInt8]) -> Bool { p[0] > 180 && p[1] > 140 && Int(p[2]) < Int(p[0]) - 60 }
            check("영상에 클릭 표시", yellow(ring[1]) && !yellow(ring[0]) && !yellow(ring[2]), "\(ring)")
            // 글자는 밝고 상자는 어두워서, 배경이 무엇이든 표시 전후로 달라진 점이 많아야 한다.
            func changed(_ a: CGImage, _ b: CGImage) -> Int {
                var n = 0
                for y in stride(from: 36, through: 64, by: 2) { for x in stride(from: 180, through: 220, by: 1) {
                    if abs(Int(EditorTest.pixel(a, x * k, y * k)[0]) - Int(EditorTest.pixel(b, x * k, y * k)[0])) > 80 { n += 1 }
                } }
                return n
            }
            let shown = changed(before, during), gone = changed(before, after)
            check("영상에 키 표시", shown > 40 && gone < shown / 4, "달라진 점 \(shown), 사라진 뒤 \(gone)")
        } catch { check("녹화 파일 읽기", false, "\(error)") }
        let clip = dir.appendingPathComponent("record-gif.mov"), gif = dir.appendingPathComponent("record-gif.gif")
        await Recorder.start(rect, on: screen, options: RecordOptions(systemAudio: true, gif: true), url: clip)
        try? await Task.sleep(for: .seconds(1.5))
        await Recorder.current?.stop()
        let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
        check("GIF 녹화", (12...40).contains(frames) && !FileManager.default.fileExists(atPath: clip.path), "\(frames)장")
        check("녹화가 끝나면 정리", Recorder.current == nil && Capture.visibleWindows.isEmpty, "")
    }
}
