@testable import PeekoCore
import AVFoundation
import AppKit

/// 몇 시간짜리 영상에 편집을 가득 넣고 열기, 고치기, 재생이 버거워지지 않는지 잰다: open Peeko.app --args --load-test <폴더> <영상>
/// 한 시간마다 자막 1,200줄, 줌 60개, 효과음 40개, 글 20개, 지운 곳 30군데를 넣는다.
@MainActor
enum LoadTest {
    private static let chimes = Chime.groups.flatMap(\.all)
    private static func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    /// 이 앱이 쓰는 메모리(MB). 활성 상태 보기에 나오는 값과 같다.
    nonisolated static var memory: Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Double(i.phys_footprint) / 1_048_576
    }
    nonisolated static var work: Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
    /// 화면을 맡은 스레드가 가장 오래 막힌 시간.
    final class Pulse: @unchecked Sendable {
        private let lock = NSLock(); private var worst = 0.0, sent = 0.0, on = true
        init() { Thread.detachNewThread { [self] in
            while lock.withLock({ on }) {
                let t = CACurrentMediaTime(), s = DispatchSemaphore(value: 0)
                lock.withLock { sent = t }
                DispatchQueue.main.async { s.signal() }
                s.wait(); let d = CACurrentMediaTime() - t
                lock.withLock { worst = max(worst, d); sent = 0 }
                usleep(1000)
            }
        } }
        func take() -> Double { lock.withLock { let w = worst; worst = 0; return w * 1000 } }
        func stop() { lock.withLock { on = false } }
    }
    static func fill(_ duration: Double) -> MovieNote.Work {
        let hours = duration / 3600; var w = MovieNote.Work(on: true)
        func each(_ perHour: Double, _ make: (Double, Int) -> Void) { let n = Int(perHour * hours); for i in 0..<n { make((Double(i) + 0.3) * duration / Double(n), i) } }
        let say = "먼저 이번 주 매출부터 볼게요".split(separator: " ").map(String.init)
        var caps: [Caption] = [], notes: [Note] = [], effects: [Effect] = [], clips: [Clip] = [], from = 0.0
        each(1200) { t, _ in
            var words: [Caption.Word] = []
            for (k, s) in say.enumerated() { let a = t + Double(k) * 0.35; words.append(Caption.Word(s, a, a + 0.33)) }
            caps.append(Caption(words: words))
        }
        each(60) { t, i in w.zooms.append(Zoom(start: t, end: t + 8, stops: [.init(t: t + 1, x: 0.3 + Double(i % 5) * 0.1, y: 0.4)])) }
        each(40) { t, i in let c = chimes[i % chimes.count]; effects.append(Effect(file: c.file, name: c.name, at: t + 3)) }
        each(20) { t, i in notes.append(Note(start: t + 20, end: t + 26, text: "\(i + 1)번째 설명")) }
        each(30) { t, _ in clips.append(Clip(start: from, end: t + 40)); from = t + 46 }
        clips.append(Clip(start: from, end: duration))
        w.captions = caps; w.notes = notes; w.effects = effects; w.clips = clips
        return w
    }
    static func live(dir: URL, movie: URL) async {
        var lines: [String] = []; let out = dir.appendingPathComponent("load-" + movie.deletingPathExtension().lastPathComponent + ".txt")
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8) }
        MovieModel.defaults = nil; Listen.silent = true
        guard let seconds = try? await AVURLAsset(url: movie).load(.duration).seconds else { say("FAIL  영상"); return }
        let full = fill(seconds); MovieNote.setWork(full, movie)
        say("영상 \(String(format: "%.1f", seconds / 3600))시간  자막 \(full.captions!.count) 줌 \(full.zooms.count) 효과음 \(full.effects!.count) 글 \(full.notes!.count) 조각 \(full.clips!.count)  편집 내용 \((try? JSONEncoder().encode(full).count / 1024) ?? 0)KB")
        say("\(MovieNote.work(movie, duration: seconds)?.captions?.count == full.captions!.count ? "PASS" : "FAIL")  편집 내용이 그대로 남음")
        let pulse = Pulse(), m0 = memory, t0 = CACurrentMediaTime()
        MovieEditor.open(movie)
        for _ in 0..<3000 where MovieEditor.open[movie] == nil { await nap(10) }
        guard let m = MovieEditor.open[movie]?.model, let w = NSApp.windows.first(where: { $0.title == movie.lastPathComponent }) else { say("FAIL  편집 창"); return }
        for _ in 0..<3000 where m.seeking { await nap(10) }
        let ready = CACurrentMediaTime() - t0
        await nap(300)
        if m.captions.isEmpty { m.captions = full.captions!; m.zooms = full.zooms; m.notes = full.notes!; m.effects = full.effects! }
        m.player.volume = 0.02
        // 화면이 잠겨 있으면 화면에 내보내는 시간이 빠져 실제보다 좋게 나온다. 결과에 함께 적는다.
        w.level = .floating; w.orderFrontRegardless(); await nap(300)
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true { say("주의  화면이 잠긴 채로 쟀음") }
        say(String(format: "%@  열기 %.2f초, 막힘 %.0fms, 메모리 +%.0fMB", ready < 3 ? "PASS" : "FAIL", ready, pulse.take(), memory - m0))
        /// 한 번 하는 데 걸린 시간, 화면이 가장 오래 멈춘 시간, 다시 재생할 준비가 될 때까지.
        func gauge(_ name: String, most: Double = 100, times: Int = 1, _ run: () -> Void) async {
            await nap(250); _ = pulse.take()
            var cost = 0.0; let a = CACurrentMediaTime()
            for _ in 0..<times { let b = CACurrentMediaTime(); run(); cost = max(cost, CACurrentMediaTime() - b); if times > 1 { await nap(16) } }
            await nap(30)
            for _ in 0..<1000 where m.seeking { await nap(5) }
            let done = CACurrentMediaTime() - a - 0.03 - Double(times > 1 ? times * 16 : 0) / 1000
            await nap(150); let p = pulse.take()
            say(String(format: "%@  %@  한 번 %.0fms, 화면 막힘 %.0fms, 준비까지 %.0fms", p < most ? "PASS" : "FAIL", name, cost * 1000, p, done * 1000))
        }
        let d = m.duration
        await gauge("가운데로 옮기기") { m.seek(d * 0.5) }
        await gauge("끝으로 옮기기") { m.seek(d * 0.97) }
        await gauge("재생선 끌기", times: 30) { m.seek(m.time - d * 0.01) }
        await gauge("나누기") { m.edit { m.reel.split(d * 0.41) } }
        await gauge("조각 지우기") { let id = m.reel.clips[m.reel.clips.count / 2].id; m.edit { m.reel.remove(id) } }
        await gauge("되돌리기") { m.undo() }
        await gauge("다시 하기") { m.redo() }
        await gauge("줌 넣기") { m.seek(d * 0.3 + 11); m.insertZoom() }
        await gauge("줌 끌기", times: 20) { if let z = m.zooms.first(where: { $0.id == m.picked }) { m.beginEdit(); m.hold(z); m.drag(z, .whole, by: 0.05) } }
        m.endEdit()
        await gauge("효과음 넣기") { m.addEffect(chimes[0], at: d * 0.3) }
        await gauge("효과음 끌기", times: 20) { if let e = m.effects.last { m.beginEdit(); m.moveEffect(e.id, to: m.reel.joined(e.at) + 0.1) } }
        await gauge("효과음 놓기") { m.endEdit() }
        await gauge("자막 패널 열기") { m.captionTab = true; m.open(.note) }
        await gauge("자막 고르기") { m.pickCaption(m.shownCaptions[m.shownCaptions.count / 2].id) }
        await gauge("자막 고치기") { if let k = m.pickedCaption { m.typeCaption(k); m.endTyping("고친 자막 한 줄입니다") } }
        await gauge("자막 크기 끌기", times: 20) { m.beginEdit(); m.changeCaptions { $0.size = $0.size > 1.3 ? 1 : $0.size + 0.02 } }
        m.endEdit()
        await gauge("배경 패널 열기") { m.open(.backdrop) }
        await gauge("배경 넣기") { m.changeStage { $0.backdrop = Stage.autoColor } }
        await gauge("소리 패널 열기") { m.open(.sound) }
        await gauge("소리 크기 끌기", times: 20) { m.levels[0] = m.levels[0] > 1.5 ? 1 : m.levels[0] + 0.02 }
        await gauge("시간 줄 늘리기", times: 20) { m.stretch(by: 1.3, m.stripWidth) }
        await gauge("시간 줄 밀기", times: 30) { m.slide(120, m.stripWidth) }
        await gauge("전체 보기") { m.stretchNone() }
        await gauge("앞을 끌어 자르기", times: 20) { m.beginEdit(); m.setStart(m.reel.clips[0].start + 1) }
        await gauge("앞 자르기 놓기") { m.endEdit() }
        for (name, at) in [("처음", 0.01), ("가운데", 0.5), ("끝", 0.95)] {
            // 앞을 잘라 냈으니 남은 곳에서 고른다.
            let from = m.reel.joined(m.trim.start), to = m.reel.joined(m.trim.end)
            m.seek(m.reel.source(from + (to - from) * at)); for _ in 0..<1000 where m.seeking { await nap(5) }
            await nap(400); _ = pulse.take(); let c = work, t = CACurrentMediaTime(), u = m.time
            m.togglePlay(); var began = -1.0
            for _ in 0..<1000 { if began < 0, m.time > u { began = CACurrentMediaTime() - t }; if CACurrentMediaTime() - t > 3 { break }; await nap(4) }
            let p = pulse.take(), load = (work - c) / (CACurrentMediaTime() - t) * 100, went = m.reel.joined(m.time) - m.reel.joined(u)
            m.stopPlaying()
            say(String(format: "%@  %@에서 재생  시작 %.0fms, 3초 동안 %.2f초 감, 화면 막힘 %.0fms, CPU %.0f%%", began > 0 && began < 0.25 && abs(went - 3) < 0.25 && p < 100 ? "PASS" : "FAIL", name, began * 1000, went, p, load))
        }
        await nap(500); let c = work; await nap(2000); say(String(format: "가만히 두었을 때 CPU %.0f%%", (work - c) / 2 * 100))
        for _ in 0..<1200 where !(m.looked && m.listened) { await nap(100) }
        say(String(format: "%@  뒤에서 살펴보기가 끝남  %.0f초, 멈춘 곳 %d군데", m.looked && m.listened ? "PASS" : "FAIL", CACurrentMediaTime() - t0, m.calm.count))
        let top = memory; say(String(format: "%@  메모리  지금 %.0fMB", top < 1200 ? "PASS" : "FAIL", top))
        w.close(); await nap(1500); say(String(format: "창을 닫은 뒤 메모리 %.0fMB", memory)); pulse.stop(); say("끝")
    }

    /// 저장과 받아쓰기. 길이가 달라도 한 장면을 만드는 데 드는 시간이 같아야 한다. minutes가 0이면 처음부터 끝까지 저장한다.
    static func save(dir: URL, movie: URL, minutes: Double) async {
        var lines: [String] = []; let out = dir.appendingPathComponent("save-" + movie.deletingPathExtension().lastPathComponent + ".txt")
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8) }
        MovieModel.defaults = nil; Listen.silent = true
        guard let seconds = try? await AVURLAsset(url: movie).load(.duration).seconds else { say("FAIL  영상"); return }
        let full = fill(seconds); MovieNote.setWork(full, movie)
        do {
            let m0 = memory, t0 = CACurrentMediaTime(), s = try await Task.detached { try await Dictation.read(movie, 0) }.value, t1 = CACurrentMediaTime(), n = await Task.detached { Dictation.parts(s).count }.value
            say(String(format: "%@  소리 읽기 %.1f초, 토막 나누기 %.1f초(%d개), 메모리 +%.0fMB", memory - m0 < 200 ? "PASS" : "FAIL", t1 - t0, CACurrentMediaTime() - t1, n, memory - m0))
        } catch { say("FAIL  소리 읽기 \(error.localizedDescription)") }
        guard let m = await MovieModel.load(movie) else { say("FAIL  열기"); return }
        /// 끝에서 그만큼만 남긴다. 앞에 지운 것이 많아야 긴 영상의 뒤쪽을 저장할 때와 같다.
        func tail(_ n: Double) {
            let t = m.reel.source(m.reel.total - n * 60); var c = m.reel.clips.filter { $0.end > t + 1 }; c[0].start = max(c[0].start, t)
            m.edit { m.reel = Reel(duration: m.duration, clips: c) }
        }
        if minutes < 0 {
            // 무엇이 느린지 가려 본다.
            tail(-minutes)
            let at = Gauge()
            let watch = Task { while !Task.isCancelled { await nap(5000); say(String(format: "    %.3f", at.value)) } }
            defer { watch.cancel() }
            func time(_ name: String) async {
                let f = dir.appendingPathComponent("save-part.mov"), t = CACurrentMediaTime(); try? await m.render(to: f) { at.value = $0 }
                say(String(format: "%@  %.1f초에 %.1f초 분량", name, CACurrentMediaTime() - t, m.trim.length)); try? FileManager.default.removeItem(at: f)
            }
            await time("모두"); let c = m.captions; m.captions = []; await time("자막 없이"); m.captions = c; m.effects = []; await time("효과음 없이"); m.captions = []; m.notes = []; m.zooms = []; await time("소리만")
            m.muted = true; await time("아무것도"); m.close(); say("끝"); return
        }
        if minutes > 0 { tail(minutes) }
        var top = memory, done = false
        var curve: [Int] = []
        let watch = Task { var i = 0; while !done { let m = memory; top = max(top, m); if i % 50 == 0 { curve.append(Int(m)) }; i += 1; await nap(100) } }
        let t = CACurrentMediaTime(), long = m.trim.length
        do {
            let f = dir.appendingPathComponent("save-out-\(movie.deletingPathExtension().lastPathComponent).mov"); try await m.render(to: f); let took = CACurrentMediaTime() - t, real = try await AVURLAsset(url: f).load(.duration).seconds
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            say(String(format: "%@  %.0f분 저장 %.0f초(%.1f배 빠르게), 길이 차이 %.3f초, %.0fMB, 메모리 5초마다 재어 최고 %.0fMB, 순간 최고 %.0fMB", abs(real - long) < 0.1 && (curve.max() ?? 0) < 700 ? "PASS" : "FAIL", long / 60, took, long / took, real - long, Double(size) / 1e6, Double(curve.max() ?? 0), Double(top)))
            try? FileManager.default.removeItem(at: f)
        } catch { say("FAIL  저장 \(error.localizedDescription)") }
        done = true; watch.cancel(); say("5초마다 메모리 \(curve)"); m.close(); say("끝")
    }
    private final class Gauge: @unchecked Sendable { var value = 0.0 }
}
