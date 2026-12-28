@testable import PeekoCore
import AppKit
import ScreenCaptureKit

/// 화면에서 무엇을 빼느냐에 따라 앱의 소리가 들어오는지 본다: --voice-try <폴더> <pid>
@MainActor
enum VoiceTry {
    final class Ear: NSObject, SCStreamOutput { var top: Float = 0, n = 0
        func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) { guard t == .audio else { return }; n += 1
            try? b.withAudioBufferList { l, _ in for x in l { let p = x.mData!.assumingMemoryBound(to: Float.self); for i in 0..<Int(x.mDataByteSize / 4) { top = max(top, abs(p[i])) } } } } }
    static func run(dir: URL, pid: pid_t) async {
        var log = ""
        guard let c = try? await Capture.content(all: true), let d = c.displays.first, let app = c.applications.first(where: { $0.processID == pid }) else { try? "없음".write(to: dir.appendingPathComponent("voice.txt"), atomically: true, encoding: .utf8); return }
        let mine = c.windows.filter { $0.owningApplication?.processID == pid && $0.isOnScreen && $0.windowLayer == 0 }, others = c.applications.filter { $0.processID != pid && $0.bundleIdentifier != "" }
        for (name, f) in [("나머지 앱만 뺌", SCContentFilter(display: d, excludingApplications: others, exceptingWindows: [])), ("같은 앱의 창 하나도 뺌", SCContentFilter(display: d, excludingApplications: others, exceptingWindows: Array(mine.prefix(1)))),
                          ("그 앱만 넣음", SCContentFilter(display: d, including: [app], exceptingWindows: []))] {
            let g = SCStreamConfiguration(); g.width = 2; g.height = 2; g.capturesAudio = true; g.excludesCurrentProcessAudio = true
            let e = Ear(), s = SCStream(filter: f, configuration: g, delegate: nil)
            do { try s.addStreamOutput(e, type: .audio, sampleHandlerQueue: DispatchQueue(label: "ear")); try await s.startCapture(); try? await Task.sleep(for: .seconds(1.5)); try await s.stopCapture() } catch { log += "\(error) " }
            log += "\(name): 가장 큰 소리 \(e.top) 묶음 \(e.n), 창 \(mine.count)\n"
        }
        try? log.write(to: dir.appendingPathComponent("voice.txt"), atomically: true, encoding: .utf8)
    }
}
