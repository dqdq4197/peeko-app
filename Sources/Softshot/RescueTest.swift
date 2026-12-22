import AVFoundation
import AppKit

enum RescueTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let work = dir.appendingPathComponent("rescue", isDirectory: true), fm = FileManager.default
        try? fm.removeItem(at: work)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        let live = work.appendingPathComponent("live.mov"), cut = work.appendingPathComponent("cut.mov"), w = 320, h = 200
        do {
            let writer = try MovieWriter(url: live, width: w, height: h, fps: 30, tracks: [])
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            // 8초 분량을 쓰고 마무리하지 않은 파일을 떠 둔다. 앱이 갑자기 꺼졌을 때와 같은 상태다.
            for i in 0..<240 {
                writer.appendVideo(made!, at: CMTime(value: CMTimeValue(i), timescale: 30))
                try await Task.sleep(for: .milliseconds(4))
            }
            try await Task.sleep(for: .milliseconds(400))
            try fm.copyItem(at: live, to: cut)
            try await writer.finish(at: CMTime(value: 240, timescale: 30))
            let whole = try await AVURLAsset(url: live).load(.duration).seconds
            check("매듭을 지어도 정상 녹화는 그대로", abs(whole - 8) < 0.1, "\(whole)초")
            // 한 장면만 오고 화면이 멈춘 녹화
            let still = work.appendingPathComponent("still.mov"), stillCut = work.appendingPathComponent("still-cut.mov")
            let quiet = try MovieWriter(url: still, width: w, height: h, fps: 30, tracks: [])
            quiet.appendVideo(made!, at: .zero)
            for i in 1...100 { quiet.hold(at: CMTime(value: CMTimeValue(i), timescale: 10)); try await Task.sleep(for: .milliseconds(8)) }
            try await Task.sleep(for: .milliseconds(300))
            try fm.copyItem(at: still, to: stillCut)
            try await quiet.finish(at: CMTime(value: 10, timescale: 1))
            let left = await Rescue.repair(stillCut) ?? 0, all = try await AVURLAsset(url: still).load(.duration).seconds
            check("멈춘 화면 녹화도 되살리기", left > 5 && abs(all - 10) < 0.1, "10초 중 \(left)초, 정상 종료 \(all)초")
            try fm.removeItem(at: still); try fm.removeItem(at: stillCut)
        } catch { check("끊긴 녹화 만들기", false, "\(error)"); return }

        Rescue.begin(cut)
        let mine = await Rescue.check(work) { _ in true }
        check("녹화 중인 앱이 있으면 건드리지 않음", mine == .busy && fm.fileExists(atPath: Rescue.note(for: cut).path), "")
        let got = await Rescue.check(work) { _ in false }
        if case let .saved(url, s) = got {
            let again = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
            check("끊긴 녹화 되살리기", url.lastPathComponent == "cut.mov" && s > 4 && s <= 8.1 && again, "8초 중 \(s)초")
        } else { check("끊긴 녹화 되살리기", false, "\(got)") }
        let none = await Rescue.check(work) { _ in false }
        check("한 번 되살리면 다시 묻지 않음", none == .none && ((try? fm.contentsOfDirectory(atPath: work.path)) ?? []).sorted() == ["cut.mov", "live.mov"], "")

        let bad = work.appendingPathComponent("bad.mov")
        try? Data("moov".utf8).write(to: bad); Rescue.begin(bad)
        let lost = await Rescue.check(work) { _ in false }
        check("읽을 수 없는 녹화", lost == .lost(bad), "\(lost)")
        check("녹화 표시는 캡처 기록에 안 보임", Rescue.note(for: Library.folder.appendingPathComponent("a.mov")).deletingLastPathComponent() != Library.folder, "")
        check("저장 공간 단계", DiskRoom.level(100_000_000) == .full && DiskRoom.level(1_000_000_000) == .low && DiskRoom.level(9_000_000_000) == .fine && (DiskRoom.free(at: live) ?? 0) > 0, DiskRoom.text(DiskRoom.free(at: live) ?? 0))
    }
    /// 실제로 화면을 녹화하기 시작하고 그대로 둔다. 밖에서 강제로 끈 뒤 되살아나는지 본다.
    @MainActor static func record(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("--check") {
            let r = await Rescue.check(dir)
            try? "\(r)".write(to: dir.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        let f = NSScreen.screens[0].frame
        await Recorder.start(CGRect(x: f.midX - 200, y: f.midY - 150, width: 400, height: 300), on: NSScreen.screens[0], options: RecordOptions(countdown: 0), url: dir.appendingPathComponent("real.mov"))
    }
}
