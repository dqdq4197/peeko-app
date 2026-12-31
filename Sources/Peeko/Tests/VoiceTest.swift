@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 정해 둔 소리를 실제 시간에 맞춰 흘려 주는 가짜 마이크. 때는 컴퓨터의 시계다.
final class FakeEar: Ear, @unchecked Sendable {
    let sound: @Sendable (Double) -> Float
    private let queue = DispatchQueue(label: "fake.ear"); private var timer: DispatchSourceTimer?, sent = 0.0
    /// 바쁜 Mac처럼 소리를 이만큼 늦게 준다.
    let late: Double
    init(late: Double = 0, _ sound: @escaping @Sendable (Double) -> Float) { self.sound = sound; self.late = late }
    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    /// 1초마다 0.1초씩 울린다.
    static func beep(_ t: Double) -> Float { t - t.rounded(.down) < 0.1 ? Float(0.4 * sin(t.truncatingRemainder(dividingBy: 1) * 2 * .pi * 1000)) : Float(0.0004 * sin(t * 777)) }
    func start(_ heard: @escaping @Sendable ([Float], Double) -> Void) async throws {
        queue.async { [self] in
            sent = Self.now; let t = DispatchSource.makeTimerSource(queue: queue); timer = t
            t.schedule(deadline: .now() + 0.02, repeating: 0.02)
            t.setEventHandler { [self] in
                let n = Int((Self.now - late - sent) * Polish.rate); guard n > 0 else { return }
                let from = sent; heard((0..<n).map { self.sound(from + Double($0) / Polish.rate) }, from); sent = from + Double(n) / Polish.rate
            }
            t.resume()
        }
    }
    func stop() { queue.async { self.timer?.cancel(); self.timer = nil } }
}

/// 목소리 입히기: 장면 멈춰 두기, 목소리 칸의 셈, 다듬기, 녹음과 화면의 때.
@MainActor
enum VoiceTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func near(_ a: Double, _ b: Double, _ e: Double = 0.01) -> Bool { abs(a - b) <= e }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("voice-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false; MovieModel.ears = nil }
        holds(check); says(check); hangul(check)
        do { try await polish(dir, check) } catch { check("목소리 다듬기", false, "\(error)") }
        do { try await made(dir, check) } catch { check("멈춘 장면 저장", false, "\(error)") }
        do { try await tardy(dir, check) } catch { check("늦게 오는 소리", false, "\(error)") }
        do { try await takes(dir, check) } catch { check("목소리 녹음", false, "\(error)") }
    }

    private static func holds(_ check: (String, Bool, String) -> Void) {
        var r = Reel(duration: 10); let id = r.hold(at: 4, 3)!
        check("멈춘 만큼 길어지고 뒤가 밀림", near(r.total, 13) && near(r.joined(4), 4) && near(r.joined(5), 8) && r.clips.count == 3 && r.clips[1].isHold, "\(r.total) \(r.joined(5))")
        let back = stride(from: 0.0, through: 13, by: 0.37).map { abs(r.joined(r.source($0)) - $0) }.max() ?? 9, inside = r.source(5.5)
        check("멈춘 동안의 때도 서로 옮겨짐", back < 1e-4 && inside > 4 && inside < 4.0002 && !r.isCut(inside), "\(back)")
        r.setHold(id, 5); check("멈춘 길이를 바꿈", near(r.total, 15) && near(r.clips[1].length, 5), "\(r.total)")
        r.hold(at: r.source(6), 1); check("멈춘 곳에서 또 멈추면 이어짐", near(r.total, 16) && r.clips.count == 3, "\(r.clips.count)")
        let kept = Reel(duration: 10, clips: r.clips); check("저장했다 열어도 같음", kept == r, "\(kept.total)")
        r.remove(id); check("멈춤을 빼면 그 장면은 남음", r.clips.count == 1 && near(r.total, 10) && r.plan.isEmpty, "\(r.clips.count) \(r.total)")
        r.hold(at: 10, 2); check("마지막 장면을 멈춤", near(r.window.length, 12) && near(r.window.end, 12), "\(r.window)")
        r = Reel(duration: 10); r.setEnd(6); r.hold(at: 6, 2); r.hold(at: 6, 1)
        check("뒤를 자른 자리에서 멈춤", near(r.window.length, 9) && r.total < 13.1, "\(r.window.length) \(r.total)")
        r.setEnd(8); check("다시 늘리면 뒤 장면이 나옴", near(r.window.length, 11), "\(r.window.length)")
        r = Reel(duration: 10); r.hold(at: 4, 3); r.dropAfter(r.source(6)); check("멈춘 중간에서 뒤를 버림", near(r.window.length, 6) && r.total < 13.1, "\(r.window.length) \(r.total)")
        r = Reel(duration: 10); r.hold(at: 4, 3); r.dropBefore(r.source(5)); check("멈춘 중간에서 앞을 버림", near(r.window.length, 8) && r.total < 13.1, "\(r.window.length) \(r.total)")
        r = Reel(duration: 10); r.hold(at: 4, 3); r.remove(r.clips[0].id); check("앞 조각을 지워도 멈춘 장면은 그대로", near(r.window.length, 9) && r.total < 13.1, "\(r.window.length) \(r.total)")
        r = Reel(duration: 10); r.split(4); r.setRate(r.clips[1].id, 2); r.hold(at: 6, 1); check("빨리 감은 조각 안에서도 멈춤", near(r.total, 8) && near(r.joined(6), 5) && r.clips.filter { $0.rate == 2 }.count == 2, "\(r.total)")
        let z = Reel(duration: 10).joined(Zoom(start: 3, end: 6, stops: [.init(t: 3, x: 0.5, y: 0.5)])); r = Reel(duration: 10); r.hold(at: 4, 3); let w = r.joined(z)
        check("멈춘 동안 줌이 이어짐", near(w.length, 6), "\(w.length)")
        check("멈춘 동안은 말하는 때로 보지 않음", Speech.joined([Calm(start: 3.5, end: 4.0)], r).first.map { near($0.end, 4, 0.05) } == true, "")
    }

    /// 한글 입력 중에도 단축키가 통하는지.
    private static func hangul(_ check: (String, Bool, String) -> Void) {
        let got = [("ㅗ", UInt16(4)), ("ㅍ", 9)].map { c, k in NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: k).flatMap { MovieEditor.latin($0).charactersIgnoringModifiers } ?? "" }
        check("한글 입력 중에도 H와 V가 통함", got == ["h", "v"], "\(got)")
    }

    private static func says(_ check: (String, Bool, String) -> Void) {
        let r = Reel(duration: 10), s = Say(file: "f", at: 1, length: 6)
        func text(_ a: [Say], _ r: Reel) -> [[Double]] { Say.placed(a, r).map { [$0.at, $0.length, $0.say.skip].map { ($0 * 100).rounded() / 100 } } }
        var c = text(Say.clear([s], r, from: 3, to: 5, next: 5), r)
        check("가운데만 다시 녹음하면 앞뒤가 남음", c == [[1, 2, 0], [5, 2, 4]], "\(c)")
        c = text(Say.clear([s], r, from: 3, to: 6.8, next: 6.8), r); check("다시 말한 뒤의 자투리는 남지 않음", c == [[1, 2, 0]], "\(c)")
        c = text(Say.clear([s], r, from: 0, to: 9, next: 9), r); check("모두 덮으면 없어짐", c.isEmpty, "\(c)")
        c = text(Say.clear([s], r, from: 8, to: 9, next: 9), r); check("닿지 않으면 그대로", c == [[1, 6, 0]], "\(c)")
        // 장면을 지우면 그 장면의 말도 빠지고, 뒤의 말은 제 장면에 붙어 있다. 되살리면 돌아온다.
        var cut = r; cut.split(3); cut.split(5); let id = cut.clips[1].id; var all = [s]
        for k in cut.clips[1...].prefix(2) { all = Say.split(all, cut, at: k.start + 1e-6) }
        cut.remove(id); c = text(all, cut); check("지운 장면의 말도 함께 빠짐", c == [[1, 2, 0], [3, 2, 4]], "\(c)")
        cut.restore(after: 0); c = text(all, cut); check("되살리면 말도 돌아옴", c == [[1, 2, 0], [3, 2, 2], [5, 2, 4]], "\(c)")
        cut.setRate(cut.clips[1].id, 2); c = text(all, cut); check("빨리 감아도 뒤의 말은 제 장면에", c == [[1, 2, 0], [3, 1, 2], [4, 2, 4]], "\(c)")
        check("손상된 값은 쓰지 않음", s.checked(10) == nil && Say(file: String(repeating: "a", count: 24) + ".m4a", at: .nan, length: 1).checked(10) == nil && Say(file: String(repeating: "a", count: 24) + ".m4a", at: 1, length: 1).checked(10) != nil, "")
    }

    /// 말소리. macOS의 읽어 주기로 만든다.
    private static func speech(_ dir: URL) -> [Float]? {
        let u = dir.appendingPathComponent("said.aiff"), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/say"); p.arguments = ["-o", u.path, "This week the sales go up. Open an order to read the note from the customer."]
        guard (try? p.run()) != nil else { return nil }; p.waitUntilExit()
        guard let f = try? AVAudioFile(forReading: u), f.length > 0, let a = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: a)) != nil else { return nil }
        let k = f.processingFormat.sampleRate / Polish.rate, d = a.floatChannelData![0], n = Int(Double(a.frameLength) / k) - 1
        return (0..<n).map { let x = Double($0) * k, i = Int(x); return d[i] + (d[min(Int(a.frameLength) - 1, i + 1)] - d[i]) * Float(x - Double(i)) }
    }
    private static func polish(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        func power(_ s: ArraySlice<Float>) -> Double { Polish.db(s.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, s.count))) }
        guard let said = speech(dir) else { check("점검할 말소리를 만들 수 없어 건너뜀", true, ""); return }
        let gap = [Float](repeating: 0, count: 48_000), clean = gap + said.map { $0 * 0.08 } + gap + said.map { $0 * 0.5 } + gap; var seed: UInt64 = 7
        let noisy = clean.map { v -> Float in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return v + (Float(seed >> 40) / Float(1 << 24) - 0.5) * 0.012 }
        let out = Polish.run(noisy), a = 48_000..<(48_000 + said.count), b = (96_000 + said.count)..<(96_000 + said.count * 2)
        let before = power(clean[b]) - power(clean[a]), after = power(out[b]) - power(out[a]), late = Polish.delay(Array(clean[b]), Array(out[b]) + gap, most: 4000), top = out.map(abs).max() ?? 0
        check("다듬어도 길이와 때가 그대로", out.count == noisy.count && late <= 48, "\(late)표본")
        check("작은 말과 큰 말이 가까워짐", before > 14 && after < before * 0.55, String(format: "%.1f → %.1fdB", before, after))
        check("듣기 좋은 크기에 맞고 찌그러지지 않음", abs(power(out[b]) + 20) < 5 && top < 0.93, String(format: "%.1fdB, 가장 큰 곳 %.2f", power(out[b]), top))
        let hush = power(noisy[4000..<40_000]), rest = power(out[4000..<40_000])
        if (try Polish.isolate(noisy)) != noisy { check("잡음이 줄어듦", rest < hush - 15, String(format: "%.0f → %.0fdB", hush, rest)) } else { check("음성 분리가 없는 Mac에서는 크기만 맞춤", true, "") }
        check("말이 없는 소리는 건드리지 않음", Polish.level(gap) == gap, "")
        let u = dir.appendingPathComponent("said.m4a"); try? FileManager.default.removeItem(at: u); try Polish.write(out, u); let read = try Polish.read(u)
        check("줄여 두어도 소리와 때가 그대로", abs(read.count - out.count) < 10 && Polish.delay(Array(out[b]), Array(read[b]), most: 200) == 0, "\(read.count - out.count)")
    }

    private static func made(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "voice.mov"), song = dir.appendingPathComponent("voice-song.wav"), out = dir.appendingPathComponent("voice-out.mov"), words = dir.appendingPathComponent("words.m4a")
        try MusicTest.tone(song, 1000, 14) { _ in 0.3 }; let tone: [Float] = (0..<240_000).map { i -> Float in let t = Double(i) / 48_000; return Float(0.3 * sin(t * 2 * .pi * 2000)) }; try? FileManager.default.removeItem(at: words); try Polish.write(tone, words)
        guard let m = await MovieModel.load(url) else { check("점검용 영상", false, ""); return }
        defer { m.close() }
        for _ in 0..<SelfTest.patient(200) where !m.listened { await nap(20) }
        await MusicTest.add(m, song); m.setMusicLevel(1); m.changeTune { $0.ducks = false }
        let file = try MusicStore.add(words, keep: true); m.songs[file] = try await Song.load(words)
        m.seek(4); await nap(200); m.freeze(); let id = m.pickedClip
        check("H로 멈춰 두면 조각 패널이 열림", m.pickedHold != nil && m.side == .clip && near(m.trim.length, 12), "\(m.trim.length)")
        m.beginEdit(); m.setHold(id!, 2.5); m.setHold(id!, 3); m.endEdit(); check("길이를 끌어 바꾸고 한 번에 취소", near(m.trim.length, 13), "\(m.trim.length)"); m.undo(); let one = m.trim.length; m.redo()
        m.edit { m.says = [Say(file: file, at: 3.5, length: 4)] }
        func save() async throws -> AVAsset { try await MovieExport.run(url, to: out, trim: m.trim, quality: .small, muted: m.muted, levels: m.levels, plan: m.reel.plan, music: m.backing); return AVURLAsset(url: out) }
        var a = try await save(); let length = try await a.load(.duration).seconds
        func size(_ hz: Double, _ from: Double, _ to: Double) async throws -> Double { try await MusicTest.loud(a, hz, from, to) }
        func gray(_ t: Double) async throws -> Int { let g = AVAssetImageGenerator(asset: a); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; return Int(EditorTest.pixel(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, 20, 20)[0]) }
        let g = [try await gray(4.05), try await gray(5.5), try await gray(6.9)], next = try await gray(9.5), prior = try await gray(2.5)
        check("저장한 영상에서 장면이 멈춤", near(one, 12) && near(length, 13, 0.06) && Set(g).count == 1, "\(length) \(prior) \(g) \(next)")
        let mic = try await size(440, 4.5, 6.5), voice = try await size(2000, 5, 7), gone = try await size(2000, 8, 9), tune = try await size(1000, 5, 6), later = try await size(440, 7.2, 7.8)
        check("멈춘 동안 목소리와 음악은 이어지고 녹화한 소리는 쉼", mic < 0.01 && near(voice, 0.3, 0.03) && gone < 0.01 && near(tune, 0.3, 0.03) && near(later, 0.2, 0.03), String(format: "%.3f %.3f %.3f %.3f %.3f", mic, voice, gone, tune, later))
        if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 2000, 5, 7, mix: i.audioMix); check("미리 듣기와 저장한 소리가 같음", near(p * 2.0.squareRoot(), voice, 0.02), String(format: "%.3f", p)) }
        m.setSayLevel(0.5); m.changeTune { $0.ducks = true }; a = try await save(); let half = try await size(2000, 5, 7), hush = try await size(1000, 5, 6)
        check("목소리 크기를 바꾸고, 말하는 동안 음악이 작아짐", near(half, 0.15, 0.02) && near(hush, 0.075, 0.02), String(format: "%.3f %.3f", half, hush))
        m.setStart(5); a = try await save(); let head = try await size(2000, 0.1, 0.4); check("앞을 자르면 그만큼 말도 잘림", head < 0.01 || near(m.voiceShots.first?.at ?? 0, m.trim.start), "\(m.voiceShots)"); m.undo()
        m.pickedSay = m.says[0].id; m.removePick(); check("⌫로 빼고 취소", m.says.isEmpty, ""); m.undo(); check("취소하면 돌아옴", m.says.count == 1, "")
        m.keep(); check("쓰는 목소리 파일은 정리하지 않음", MovieNote.songs(url).contains(file), "")
    }

    private static func tardy(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(try await MusicTest.film(dir, "tardy.mov")) else { check("점검용 영상", false, ""); return }
        defer { m.close() }
        // 앞의 점검이 똑같은 영상을 만들었으면 그 편집을 이어받으므로 비우고 시작한다.
        m.says = []
        MovieModel.ears = { FakeEar(late: 1.2, FakeEar.beep) }
        m.record(); for _ in 0..<SelfTest.patient(800) where m.take?.hot != true { await nap(10) }
        let end = FakeEar.now + 1.5; while FakeEar.now < end { await nap(20) }
        m.togglePlay(); let said = m.take?.length ?? 0
        for _ in 0..<SelfTest.patient(300) where m.take != nil { await nap(20) }
        check("소리가 늦게 와도 말끝이 잘리지 않음", said > 1.4 && near(m.says.first?.length ?? 0, said, 0.05), "\(m.says.first?.length ?? 0) / \(said)")
    }

    private static func takes(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "take.mov")
        guard let m = await MovieModel.load(url) else { check("점검용 영상", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 760), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 || !m.listened { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("voice-\(n).png")) }
        MovieModel.ears = { FakeEar(FakeEar.beep) }
        m.open(.sound); await nap(350); snap("idle")
        /// 녹음하는 동안 화면의 때와 컴퓨터의 때를 함께 적는다.
        var log: [(host: Double, at: Double, since: Double)] = []
        /// 바쁜 Mac에서는 울린 순간에 화면이 멈춰 있어 견줄 기록이 없을 수 있다. 적는 동안에는 울린 순간의 기록이 적어도 하나 모일 때까지 이어 간다.
        func roll(_ s: Double, _ note: Bool = true) async {
            let since = FakeEar.now, end = since + s
            func caught() -> Bool { !note || log.contains { l in let h = l.host.rounded(); return l.host > since && l.since > 0.25 && abs(l.host - h) < 0.12 && h > since + 0.1 && h + 0.15 < FakeEar.now } }
            while FakeEar.now < end || (!caught() && FakeEar.now < end + 8), m.take != nil { if note, m.take?.hot == true, m.player.rate != 0 { log.append((FakeEar.now, m.playheadSource, FakeEar.now - since)) }; await nap(12) }
        }
        func hot() async { for _ in 0..<SelfTest.patient(500) where m.take?.hot != true { await nap(10) } }
        func ended() async { for _ in 0..<SelfTest.patient(500) where m.take != nil { await nap(20) } }
        /// 녹음한 소리에서 울린 때마다, 그 순간 화면이 보여 주던 장면과 얼마나 어긋나는지.
        func drift(_ s: Say) throws -> [Double] {
            let all = try Polish.read(MusicStore.url(s.file)), box = 48; var out: [Double] = [], quiet = 0
            for i in stride(from: 0, to: all.count - box, by: box) { let loud = all[i..<(i + box)].contains { abs($0) > 0.1 }; if loud { if quiet > 200, i > 4800 { out.append(Double(i) / Polish.rate) }; quiet = 0 } else { quiet += 1 } }
            let base = m.reel.joined(s.at)
            return out.compactMap { t -> Double? in
                // 울린 순간은 컴퓨터 시계의 정각이다. 그 앞뒤의 기록에서 화면의 때를 구한다.
                // 다시 흐르기 시작하는 순간에는 재생기가 예약한 때를 기다리므로 때가 제자리에 서 있다. 그 기록은 쓰지 않는다.
                log.filter { $0.since > 0.25 }.compactMap { l -> Double? in let h = l.host.rounded(); return abs(l.host - h) < 0.12 ? m.reel.joined(l.at) + h - l.host - (base + t) : nil }.filter { abs($0) < 0.6 }.min { abs($0) < abs($1) }
            }
        }
        /// 마이크와 재생기는 컴퓨터의 시계로 흐른다. 얼마 뒤에 한 번 보지 않고, 그 단계가 이어지는 동안 내내 본다.
        func during(_ p: Take.Phase, _ note: String, _ see: (Double) -> Void) async {
            // 그림 한 장이 느린 Mac에서는 2초를 넘겨 그동안 아무것도 보지 못한다. 앞의 말을 들려주는 동안에는 충분히 본 뒤에 찍는다.
            var n = 0, shot = false
            while let t = m.take, t.phase == p {
                see(t.count); n += 1
                if !shot, n >= 4, p == .counting || (n >= 8 && t.count < 1) { shot = true; snap(note) }
                await nap(10)
            }
        }
        m.record(); check("누르면 마이크부터 켬", m.take?.phase == .opening && m.side == .sound, "")
        for _ in 0..<SelfTest.patient(300) where m.take?.phase != .counting { await nap(10) }
        // 다 세기 직전에는 재생기가 시작할 때를 미리 받아 둔다.
        var stood = 0, stirred = 0; await during(.counting, "count") { left in if m.time == 0 && (m.player.rate == 0 || left < 0.5) { stood += 1 } else { stirred += 1 } }
        check("셋을 세는 동안 영상은 멈춰 있음", stood > 0 && stirred == 0, "\(stood) \(stirred)")
        await hot(); await roll(1.9); snap("rolling"); check("녹음하는 동안 영상 소리는 꺼짐", m.player.isMuted && m.playing, "")
        m.recital?.toggle(); await roll(1.2, false); for _ in 0..<SelfTest.patient(10) where !m.reel.clips.contains(where: { $0.isHold && $0.length > 1 }) { await nap(50) }; snap("holding")
        check("녹음하며 장면을 멈춤", m.take?.holding == true && m.player.rate == 0 && m.reel.clips.contains { $0.isHold && $0.length > 1 }, "\(m.reel.total)")
        m.recital?.toggle(); await roll(1.6); let live = m.reel.joined(m.time) - (m.take?.length ?? 0); m.togglePlay(); await ended()
        guard let s = m.says.first, let h = m.reel.clips.first(where: \.isHold) else { check("녹음이 들어감", false, "\(m.says.count)"); return }
        check("재생선이 말하는 곳에 있음", abs(live) < 0.12, String(format: "%.3f", live))
        check("멈춘 장면과 목소리가 함께 들어감", h.length > 1.1 && near(s.length, m.reel.joined(m.time), SelfTest.virtual ? 0.25 : 0.05) && s.at == 0 && m.done.count == 1 && m.pickedSay == s.id && !m.player.isMuted, "멈춤 \(h.length) 말 \(s.length)")

        let off = try drift(s), all = m.ruler(m.stripWidth); check("길어져도 시간 줄에 다 담김", all.x(m.reel.total) <= all.width - all.grip + 1, "\(all.x(m.reel.total)) / \(all.width)"); check("화면과 목소리의 때가 맞음", off.count >= 2 && off.allSatisfy { abs($0) < 0.04 }, off.map { String(format: "%.0fms", $0 * 1000) }.joined(separator: " "))
        await nap(400); snap("done"); check("녹음하면 목소리 줄이 펼쳐짐", m.layer == .voice, ""); w.appearance = NSAppearance(named: .aqua); await nap(300); snap("light"); w.appearance = NSAppearance(named: .darkAqua)
        // 가운데부터 다시. 앞의 말을 듣고 이어 말한다.
        let before = m.says, total = m.reel.total; m.seek(m.reel.source(3)); await nap(250); log = []; m.record()
        for _ in 0..<SelfTest.patient(300) where m.take?.phase != .leading { await nap(10) }
        // 재생기는 떠날 때를 미리 받아 두므로, 남은 때가 줄기 시작한 뒤부터 본다. 남은 때와 화면의 때는 같은 순간에 바뀐다.
        var led: [Double] = [], hushed = false
        await during(.leading, "lead") { left in if left < 1.999 { led.append(m.reel.joined(m.time) - (3 - left)); if m.player.isMuted, left > 0.05 { hushed = true } } }
        check("앞의 말을 2초 들려줌", !hushed && led.count > 2 && led.allSatisfy { abs($0) < (SelfTest.virtual ? 0.25 : 0.12) }, "\(led.count)번, 어긋난 때 \(led.min() ?? -9)~\(led.max() ?? -9), 크게 어긋난 \(led.enumerated().filter { abs($0.element) > 0.1 }.map { "\($0.offset):\(String(format: "%.2f", $0.element))" }.prefix(8))")
        await hot(); await roll(0.9, false); snap("again"); m.togglePlay(); await ended()
        let p = m.spoken; check("녹음한 만큼만 바뀌고 앞뒤는 남음", p.count == 3 && near(p[0].length, 3, 0.02) && near(p[1].at, 3, 0.02) && p[2].say.file == s.file && near(p[2].at, p[1].at + p[1].length, 0.03) && near(p[2].say.skip, p[2].at, 0.05) && near(m.reel.total, total), "\(p.map { [$0.at, $0.length, $0.say.skip] })")
        m.undo(); check("⌘Z로 다시 녹음하기 전으로", m.says == before, "\(m.says.count)")
        // 앞의 말을 들려주기 직전에 Mac이 멈칫하면 지나간 만큼 앞에서 떠난다. 떠날 때를 기다리는 동안에도 재생선이 옛 자리를 가리키면 안 된다.
        m.seek(m.reel.source(3)); await nap(250); m.record()
        for _ in 0..<SelfTest.patient(300) where m.take?.phase != .leading { await nap(10) }
        Thread.sleep(forTimeInterval: 1.1); var late: [Double] = []
        await during(.leading, "late") { left in if left < 1.999 { late.append(m.reel.joined(m.time) - (3 - left)) } }
        check("들려주기 전에 Mac이 멈칫해도 재생선이 뒤로 가지 않음", late.count > 2 && late.allSatisfy { abs($0) < (SelfTest.virtual ? 0.25 : 0.12) }, "\(late.count)번, \(late.min() ?? -9)~\(late.max() ?? -9)")
        m.recital?.cancel(); await nap(100)
        // 셋을 다 센 순간에 Mac이 멈칫해도 때가 맞는지. 재생을 시작할 때를 일부러 놓치게 한다.
        m.seek(0); await nap(250); log = []; m.record()
        for _ in 0..<SelfTest.patient(600) where m.take?.phase != .counting || (m.take?.count ?? 3) > 0.5 { await nap(10) }
        Thread.sleep(forTimeInterval: 1); await hot(); await roll(1.7)
        m.togglePlay(); await ended()
        if let s = m.says.first(where: { $0.id == m.pickedSay }) { let off = try drift(s); check("시작할 때 Mac이 멈칫해도 때가 맞음", !off.isEmpty && off.allSatisfy { abs($0) < 0.04 }, off.map { String(format: "%.0fms", $0 * 1000) }.joined(separator: " ")) } else { check("시작할 때 Mac이 멈칫해도 때가 맞음", false, "녹음 없음") }
        m.undo()
        // 버리기
        m.seek(m.reel.source(m.reel.total - 1)); await nap(250); m.record(); await hot(); await roll(0.4, false); m.recital?.toggle(); await roll(0.3, false); m.recital?.cancel(); await nap(100)
        check("Esc로 버리면 그대로", m.says == before && near(m.reel.total, total) && m.before == nil && m.take == nil && !m.player.isMuted, "\(m.reel.total) \(total)")
        // 영상이 끝나면 마지막 장면에서 이어 말한다. 말이 끝나면 저절로 멈춘다.
        m.seek(m.reel.source(m.trim.end - 0.8)); await nap(250)
        let limit = Limit(); MovieModel.ears = { FakeEar { t in t < limit.at ? Float(0.2 * sin(t * 2500)) : 0 } }
        m.record(); await hot(); limit.at = FakeEar.now + 2.2; for _ in 0..<SelfTest.patient(200) where m.take?.tail != true && m.take != nil { await nap(20) }
        check("영상이 끝나면 마지막 장면에 멈춤", m.take?.tail == true && m.player.rate == 0, "")
        snap("tail"); await ended()
        // 남은 영상은 0.8초다. 그보다 길게 말한 만큼만 길어져야 한다. 말이 끝난 뒤의 빈 때는 0.4초만 남긴다.
        let long = m.says.first { $0.id == m.pickedSay }?.length ?? 0
        check("말이 끝나면 저절로 멈추고 빈 곳은 남지 않음", m.says.count >= 2 && long >= 2.5 && long <= SelfTest.slack(2.95) && near(m.reel.total - total, long - 0.8, 0.05), "\(m.reel.total - total) \(long)")
        let kept = m.says; m.keep(); if let again = await MovieModel.load(url) { check("다시 열어도 그대로", again.says == kept && again.songs[kept[0].file] != nil && near(again.reel.total, m.reel.total), "\(again.says.count)"); again.close() }
        // 마이크를 쓸 수 없을 때
        MovieModel.ears = { NoEar() }; m.record(); await nap(200); check("마이크가 없으면 알리고 그만둠", m.take == nil && m.says == kept && m.before == nil, "")
    }
    /// 진짜 편집 창에서 자판으로 녹음한다.
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("voice.txt"), atomically: true, encoding: .utf8) }
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("store", isDirectory: true); Listen.silent = true
        defer { MusicStore.folder = real; Listen.silent = false; MovieModel.ears = nil }
        guard let url = try? await MusicTest.film(dir, "voice-live.mov") else { check("동영상", false, ""); return }
        let said = speech(dir) ?? [], zero = FakeEar.now; MovieModel.ears = { FakeEar { t in said.isEmpty ? FakeEar.beep(t) : said[Int(max(0, t - zero) * Polish.rate) % said.count] } }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900)
        func save(_ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } }
        func press(_ c: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) } } }
        press("v", 9); await nap(300); check("V로 녹음을 시작함", m.take != nil && m.side == .sound, "")
        for _ in 0..<SelfTest.patient(500) where m.take?.hot != true { await nap(10) }
        var times: [Double] = []; for _ in 0..<90 { await nap(16); times.append(m.time) }
        let stuck = zip(times, times.dropFirst()).reduce(into: (0, 0)) { r, p in r.0 = p.0 == p.1 ? r.0 + 1 : 0; r.1 = max(r.1, r.0) }.1
        check("녹음하는 동안 재생선이 매끄럽게 감", stuck < 8 && times.last! > 1, "가장 오래 멈춘 칸 \(stuck)"); await save("rolling")
        press("h", 4); await nap(900); check("H로 장면이 멈춤", m.take?.holding == true, ""); await save("holding"); press("h", 4); await nap(700); check("H로 다시 흐름", m.take?.holding == false && m.player.rate == 1, "")
        press("s", 1); press("[", 33); press("]", 30); press("t", 17); press("\u{7f}", 51); check("녹음하는 동안 다른 단축키는 쉼", m.reel.clips.count == 3 && m.take != nil && m.notes.isEmpty && near(m.trim.start, 0) && m.reel.clips.last!.end > 9.9, "\(m.reel.clips.count)")
        press(" ", 49); for _ in 0..<SelfTest.patient(300) where m.take != nil { await nap(20) }
        await nap(600); check("Space로 멈추면 목소리가 들어감", m.says.count == 1 && m.says[0].clean != nil, "\(m.says.first?.length ?? 0)"); await save("done")
        // 물음표를 눌러 전과 뒤를 들어 본다.
        func help() -> NSWindow? { NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") } }
        func tap(_ v: NSWindow, _ p: CGPoint) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.sendEvent(e) }; await nap(30) } }
        let x = w.frame.width - SideRail.width - PanelSize.width + 1 + PanelSize.inset + 34 + 34 + 5 + 6, y = w.frame.height - (47 + 40 + CGFloat(m.levels.count + (m.doubled == nil ? 0 : 1)) * 35 + 6 + 30 + 8 + 15)
        await tap(w, CGPoint(x: x, y: y)); await nap(700); let h = help(); check("물음표를 누르면 설명이 열림", h != nil, "\(Int(x)) \(Int(y))")
        if let h {
            if let i = try? await Capture.image(ofWindow: CGWindowID(h.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-help.png"), scale: 2) }
            await nap(700); check("다른 데로 가지 않아도 열린 채", help() != nil, ""); m.popup.close(); await nap(500); check("설명이 닫힘", help() == nil, "")
        }
        let voice = m.says[0], polished = m.polished; Compare.shared.play(voice, clean: false); await nap(300); let a = Compare.shared.side; Compare.shared.play(voice, clean: true); let b = Compare.shared.side
        check("원래와 다듬은 뒤를 바꿔 들음", a == false && b == true && m.polished == polished, ""); Compare.shared.play(voice, clean: true); check("다시 누르면 멈춤", Compare.shared.side == nil, "")
        press("z", 6, .command); await nap(400); check("⌘Z로 한 번에 되돌림", m.says.isEmpty && m.reel.isWhole, ""); press("z", 6, [.command, .shift]); await nap(400); check("⇧⌘Z로 다시", m.says.count == 1, "")
        m.seek(m.reel.source(2.6)); await nap(300); press("v", 9); for _ in 0..<SelfTest.patient(500) where m.take?.phase != .leading { await nap(10) }
        await nap(600); await save("lead"); for _ in 0..<SelfTest.patient(500) where m.take?.hot != true { await nap(10) }
        await nap(500); press("\u{1b}", 53); await nap(400); check("Esc로 버림", m.take == nil && m.says.count == 1 && m.side == .sound, "")
        m.pickedSay = nil; m.seek(m.reel.source(5)); await nap(200); press("h", 4); await nap(700); check("H로 멈춘 장면을 넣음", m.pickedHold != nil && m.side == .clip, ""); await save("hold")
        check("끝", true, "")
    }
    private final class Limit: @unchecked Sendable { var at = Double.infinity }
    private final class NoEar: Ear { func start(_ heard: @escaping @Sendable ([Float], Double) -> Void) async throws { throw CaptureError("점검: 마이크가 없습니다") }; func stop() {} }
}
