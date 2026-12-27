@testable import PeekoCore
import AVFoundation
import AppKit

/// 고른 초당 장수대로 실제로 녹화되는지 잰다: Peeko --pace-try <폴더>. 화면 가운데에 다른 프로그램의 움직이는 창을 띄워 두고 쓴다.
@MainActor
enum PaceTry {
    static func run(dir: URL) async {
        setvbuf(stdout, nil, _IONBF, 0)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        let screen = NSScreen.main!, f = screen.visibleFrame, rect = CGRect(x: f.midX - 200, y: f.midY - 125, width: 400, height: 250)
        print("INFO  권한 \(CGPreflightScreenCaptureAccess()), 화면 \(screen.maximumFramesPerSecond)Hz")
        // 녹화는 우리 앱의 창을 빼므로, 움직이는 그림은 다른 프로그램이 띄운 것이어야 한다.
        for rate in [30, 60, 120] {
            let url = dir.appendingPathComponent("pace-\(rate).mov"); try? FileManager.default.removeItem(at: url)
            var o = RecordOptions(); o.raw = true; o.rate = rate
            await Recorder.start(rect, on: screen, options: o, url: url)
            guard let r = Recorder.current, r.ready else { print("FAIL  녹화 시작"); return }
            try? await Task.sleep(for: .seconds(4)); await r.stop(); try? await Task.sleep(for: .seconds(0.6))
            let n = (try? await PaceTest.frames(url)) ?? 0, a = AVURLAsset(url: url), d = (try? await a.load(.duration).seconds) ?? 0
            let found = await MovieModel.load(url); let clean = found?.raw != nil; found?.close()
            print(String(format: "INFO  고른 값 %d장: 담긴 장면 %d개 / %.2f초 = 초당 %.1f장, 알아낸 값 %d, 포인터 없는 화면 %@", rate, n, d, Double(n) / max(0.1, d), found?.sourceRate ?? 0, clean ? "있음" : "없음"))
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: RawStore.folder)
    }
}
