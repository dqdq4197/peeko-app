@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 캡처와 녹화 소리가 알맞은 크기와 길이인지, 켜고 끈 대로 나는지 본다. 소리를 실제로 내지는 않는다.
@MainActor
enum CueTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-cue-\(getpid())".box, store = UserDefaults(suiteName: suite)!, was = (Cue.defaults, Cue.silent)
        Cue.defaults = store; Cue.silent = true
        defer { (Cue.defaults, Cue.silent) = was; store.removePersistentDomain(forName: suite) }

        // 소리: 깨지지 않고, 0.1초 안에 들리기 시작하고, 정해 둔 때까지는 잦아든다.
        var bad: [String] = [], notes: [String] = []
        for c in Cue.allCases {
            var takes: [[[Double]]] = []
            for t in 0..<Cue.takes {
                let s = c.samples(t), top = s.flatMap { $0 }.map(abs).max() ?? 0, rate = Strike.rate
                let begin = s[0].firstIndex { abs($0) > top * 0.1 } ?? .max
                // 스피커로 나오기까지 늦는 0.05초를 뺀 때 뒤로는 가장 셀 때의 100분의 1보다 작다.
                let from = min(s[0].count, Int((c.quiet - 0.05) * rate)), rest = s.map { $0[from...].map(abs).max() ?? 0 }.max()!
                if !s.allSatisfy({ $0.allSatisfy(\.isFinite) }) || top > 0.6 || top < 0.05 || Double(begin) > rate * 0.02 || rest > top * 0.01 || abs(s[0].last!) > 0.0005 {
                    bad.append(String(format: "%@%d 최대 %.2f 시작 %d 남음 %.4f", c.rawValue, t, top, begin, rest / top))
                }
                if t == 0 { notes.append(String(format: "%@ %.2f", c.rawValue, top)) }
                takes.append(s)
            }
            if takes[0] == takes[1] || takes[0] != c.samples(0) { bad.append("\(c.rawValue) 세 벌") }
        }
        check("안내 소리의 크기와 길이", bad.isEmpty, bad.isEmpty ? notes.joined(separator: ", ") : bad.joined(separator: " / "))
        // 시작과 끝은 같은 두 음을 거꾸로 낸다.
        let a = pitch(.start, 0.03), b = pitch(.start, 0.2), c = pitch(.stop, 0.03), d = pitch(.stop, 0.2)
        check("시작은 올라가고 끝은 내려오는 소리", a == 587 && b == 880 && c == 880 && d == 587, "\(a)→\(b), \(c)→\(d)")
        // 귀로도 확인할 수 있게 모두 남긴다.
        for c in Cue.allCases { for t in 0..<Cue.takes { try? c.wav(t).write(to: dir.appendingPathComponent("cue-\(c.rawValue)\(t).wav")) } }
        let file = dir.appendingPathComponent("cue-tick0.wav")
        let f = try? AVAudioFile(forReading: file)
        check("macOS가 읽는 소리", f?.fileFormat.channelCount == 2 && f?.fileFormat.sampleRate == 48_000 && f?.length == AVAudioFramePosition(Cue.tick.samples()[0].count), "\(f?.length ?? 0)")

        for (view, name) in [(AnyView(CaptureSettings()), "cue-capture"), (AnyView(RecordSettings()), "cue-record")] {
            let v = NSHostingView(rootView: view.frame(width: 520, height: 520)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 520)
            EditorTest.snapshot(v, dir.appendingPathComponent(name + ".png"))
        }

        // 언제 내는지
        func heard(_ run: () -> Void) -> [Cue] { let n = Cue.log.last?.at, k = Cue.log.count; run(); return Cue.log.count == k && Cue.log.last?.at == n ? [] : Array(Cue.log.suffix(max(1, Cue.log.count - k))).map(\.cue) }
        check("처음에는 똑딱과 칼림바", heard { Cue.captured() } == [.tick] && heard { Cue.recording(.start) } == [.start], "")
        store.set(Cue.pop.rawValue, forKey: Pref.captureCue)
        let picked = heard { Cue.captured() }
        store.set("start", forKey: Pref.captureCue); let odd = Cue.shot; store.set("없는 소리", forKey: Pref.captureCue)
        check("고른 캡처 소리", picked == [.pop] && odd == .tick && Cue.shot == .tick, "\(picked)")
        store.set(Cue.none, forKey: Pref.captureCue)
        check("캡처 소리만 끔", heard { Cue.captured() }.isEmpty && heard { Cue.recording(.stop) } == [.stop], "")
        store.removeObject(forKey: Pref.captureCue); store.set(false, forKey: Pref.recordSound)
        var wait = -1.0
        check("녹화 소리만 끔", heard { wait = Cue.recording(.start) }.isEmpty && wait == 0 && heard { Cue.captured() } == [.tick], "기다림 \(wait)")
        await pausing(dir, store, check)
    }
    /// 멈출 때는 바로, 마이크를 쓰면 이을 때는 소리가 잦아든 뒤에. 그래야 소리가 영상에 들어가지 않는다.
    private static func pausing(_ dir: URL, _ store: UserDefaults, _ check: (String, Bool, String) -> Void) async {
        func made(_ hears: Bool) -> Recorder? { let u = dir.appendingPathComponent("cue-\(UUID().uuidString).mov"); return try? Recorder.rehearse(u, hears: hears) }
        store.set(true, forKey: Pref.recordSound)
        guard let r = made(true), let free = made(false) else { check("멈춤 점검 준비", false, ""); return }
        r.togglePause(); let stopped = r.paused && Cue.log.last?.cue == .pause
        r.togglePause(); let rang = Cue.log.last, held = r.paused
        await SelfTest.until(3000) { !r.paused }
        let gap = Moment.now - (rang?.at ?? 0)
        check("마이크를 쓰면 소리가 잦아든 뒤 이어 녹화", stopped && rang?.cue == .resume && held && !r.paused && gap >= Cue.resume.quiet - 0.001, String(format: "%.2f초 뒤", gap))
        // 이어지기를 기다리다 다시 누르면 멈춘 채로 있고, 그다음에 누르면 이어진다.
        r.togglePause(); r.togglePause(); await Moment.pass(100); r.togglePause(); await Moment.pass(700); let still = r.paused
        r.togglePause(); await SelfTest.until(3000) { !r.paused }
        check("이어지기 전에 다시 누르면 그대로 멈춤", still && !r.paused, "")
        free.togglePause(); free.togglePause()
        check("마이크를 안 쓰면 바로 이어 녹화", !free.paused && Cue.log.last?.cue == .resume, "")
        store.set(false, forKey: Pref.recordSound); let n = Cue.log.count, last = Cue.log.last?.at
        r.togglePause(); let off = r.paused; r.togglePause()
        check("소리를 끄면 기다리지 않음", off && !r.paused && Cue.log.count == n && Cue.log.last?.at == last, "멈춤 \(off) 이어짐 \(!r.paused) 소리 \(n)→\(Cue.log.count) \(Cue.log.last?.cue.rawValue ?? "") 설정 \(String(describing: store.object(forKey: Pref.recordSound)))")
    }
    /// 그때 가장 센 음의 높이. 아는 두 음 가운데서만 고른다.
    private static func pitch(_ c: Cue, _ at: Double) -> Int {
        let s = c.samples()[0], from = Int(at * Strike.rate), n = 2400
        func force(_ f: Double) -> Double {
            var x = 0.0, y = 0.0
            for i in 0..<n { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n)), p = 2 * .pi * f * Double(i) / Strike.rate; x += s[from + i] * w * cos(p); y += s[from + i] * w * sin(p) }
            return x * x + y * y
        }
        return force(587.3) > force(880) ? 587 : 880
    }
}
