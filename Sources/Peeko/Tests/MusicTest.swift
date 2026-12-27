@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 음악 넣기: 크기 셈, 이은 동영상에 깔기, 내보낸 소리, 음악 줄의 조작.
@MainActor
enum MusicTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    /// 때마다의 크기를 정해 한 가지 높이의 소리를 만든다.
    static func tone(_ url: URL, _ hz: Double, _ seconds: Double, channels: Int = 1, aac: Bool = false, _ size: (Double) -> Double) throws {
        try? FileManager.default.removeItem(at: url)
        let f = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: AVAudioChannelCount(channels))!, n = Int(seconds * 44_100), p = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
        p.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { let t = Double(i) / 44_100, v = Float(size(t) * sin(t * 2 * .pi * hz)); for c in 0..<channels { p.floatChannelData![c][i] = v } }
        try AVAudioFile(forWriting: url, settings: aac ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000 * channels] : f.settings).write(from: p)
    }
    /// 그동안 그 높이의 소리가 얼마나 큰지(0~1).
    static func loud(_ asset: AVAsset, _ hz: Double, _ from: Double, _ to: Double, mix: AVAudioMix? = nil) async throws -> Double {
        let r = try AVAssetReader(asset: asset), t = try await asset.loadTracks(withMediaType: .audio)
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000))
        let o = AVAssetReaderAudioMixOutput(audioTracks: t, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        o.audioMix = mix; r.add(o); r.startReading(); var x = 0.0, y = 0.0, i = 0
        while let s = o.copyNextSampleBuffer() {
            guard let b = s.dataBuffer else { continue }
            var d = [Int16](repeating: 0, count: b.dataLength / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: &d)
            for v in d { let p = Double(i) * 2 * .pi * hz / 48_000; x += Double(v) * cos(p); y += Double(v) * sin(p); i += 1 }
        }
        // 두 채널을 하나로 합치면 √2배로 커진다.
        return hypot(x, y) * 2 / (48_000 * (to - from)) / 32768 / 2.0.squareRoot()
    }
    /// 3~5초에 말하는(440Hz) 10초짜리 녹화.
    static func film(_ dir: URL, _ name: String = "music.mov") async throws -> URL {
        let url = dir.appendingPathComponent(name), voice = dir.appendingPathComponent("music-voice.caf"), silent = dir.appendingPathComponent("reel-silent.mov")
        if !FileManager.default.fileExists(atPath: silent.path) { try await ReelTest.movie(dir.appendingPathComponent("music-base.mov")) }
        try tone(voice, 440, 10) { $0 >= 3 && $0 < 5 ? 0.2 : 0.0005 }
        let film = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1))
        try film.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
        try film.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await AVURLAsset(url: voice).loadTracks(withMediaType: .audio)[0], at: .zero)
        try? FileManager.default.removeItem(at: url)
        let e = AVAssetExportSession(asset: film, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = url; e.outputFileType = .mov; await e.export()
        if let x = e.error { throw x }; try ReelTest.own(url)
        return url
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("music-store-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? FileManager.default.removeItem(at: MusicStore.folder); MusicStore.folder = real; Listen.silent = false }
        sums(check: check)
        do { try await crowd(dir, check) } catch { check("소리를 한꺼번에 읽기", false, "\(error)") }
        do { try await mixing(dir, check) } catch { check("음악 섞기", false, "\(error)") }
        do { try await window(dir, check) } catch { check("음악 줄", false, "\(error)") }
    }

    /// 코어 수보다 많은 소리를 한꺼번에 읽어도 서로 기다리다 멈추지 않는지.
    private static func crowd(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("crowd.wav"), n = ProcessInfo.processInfo.activeProcessorCount * 2 + 2; try tone(url, 500, 12) { _ in 0.3 }
        final class Done { var n = 0, wrong = 0 }
        let done = Done(), began = CACurrentMediaTime()
        for i in 0..<n {
            let job = Task.detached { () -> Bool in
                switch i % 3 {
                case 0: return try await abs(Song.load(url).seconds - 12) < 0.05
                case 1: return try await abs(Dictation.read(url, 0).count - 12 * Dictation.rate) < Dictation.rate / 10
                default: let a = AVURLAsset(url: url); return await CalmMap.volumes(a, try await a.loadTracks(withMediaType: .audio)[0])?.isEmpty == false
                }
            }
            Task { if (try? await job.value) != true { done.wrong += 1 }; done.n += 1 }
        }
        // 스레드가 모두 묶이면 Task.sleep도 깨어나지 않고 뒤의 점검도 끝나지 않는다. 그래서 다른 시계로 지켜보다가 그만둔다.
        let watch = DispatchWorkItem { print("FAIL  소리를 한꺼번에 많이 읽다가 멈춤  \(done.n)/\(n)"); fflush(stdout); _exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(SelfTest.patient(20)), execute: watch); defer { watch.cancel() }
        for _ in 0..<SelfTest.patient(400) where done.n < n { await Moment.pass(50) }
        check("소리를 한꺼번에 많이 읽어도 멈추지 않음", done.n == n && done.wrong == 0, String(format: "%d/%d, 틀린 것 %d, %.2f초", done.n, n, done.wrong, CACurrentMediaTime() - began))
    }

    private static func sums(check: (String, Bool, String) -> Void) {
        var t = Tune(file: "", name: "")
        func span(_ l: Double, _ s: Double) -> [Double] { let p = t.span(l, s); return [p.from, p.to] }
        let all = span(20, 8); t.start = 4; let late = span(20, 8); t.end = 9; let short = span(20, 8); t.start = 30; t.end = nil; let far = span(20, 8)
        t.start = 4; t.loops = false; let once = span(20, 8), cut = span(6, 8)
        check("음악이 놓이는 자리", all == [0, 20] && late == [4, 20] && short == [4, 9] && far == [19.5, 20] && once == [4, 12] && cut == [4, 6], "\(all) \(late) \(short) \(far) \(once) \(cut)")
        let s = Score(at: 2, length: 18, seconds: 8, fades: true, speech: [Calm(start: 5, end: 7), Calm(start: 19, end: 19.5)])
        let v = [1, 2, 4, 4.85, 6, 7.3, 9, 17.9, 19, 20].map { (s.volume($0) * 100).rounded() / 100 }
        check("말할 때와 끝에서 작아짐", v[0] == 0 && v[1] == 1 && v[2] == 1 && abs(v[3] - 0.625) < 0.02 && v[4] == 0.25 && abs(v[5] - 0.625) < 0.02 && v[6] == 1 && v[7] == 1 && abs(v[8] - 0.125) < 0.02 && v[9] == 0, "\(v)")
        check("크기가 바뀌는 때가 겹치지 않음", zip(s.points, s.points.dropFirst()).allSatisfy { $1.t > $0.t } && s.points.first?.t == 2 && s.points.last?.t == 20, "\(s.points.count)")
        let talk = Speech.spans([1, 1.1, 1.2, 1.3, 1.6, 1.7, 4, 6, 6.1, 6.2, 6.3])
        check("말하는 동안을 이음", talk.count == 2 && abs(talk[0].start - 1) < 0.01 && abs(talk[0].end - 1.8) < 0.01 && abs(talk[1].start - 6) < 0.01, "\(talk)")
        var r = Reel(duration: 10); r.split(2); r.split(5); r.remove(r.clips[1].id); r.setRate(r.clips[1].id, 2)
        let j = Speech.joined([Calm(start: 1, end: 3), Calm(start: 8, end: 9)], r)
        check("잘라낸 말은 빼고 이은 때로 옮김", j.count == 2 && abs(j[0].start - 1) < 0.01 && abs(j[0].end - 2) < 0.01 && abs(j[1].start - 3.5) < 0.01 && abs(j[1].end - 4) < 0.01, "\(j)")
        let name = String(repeating: "a", count: 24)
        check("보관함 이름만 받음", MusicStore.valid(name + ".mp3") && !MusicStore.valid("../x.mp3") && !MusicStore.valid(name) && !MusicStore.valid(name + ".m/a") && MusicStore.canAdd(URL(fileURLWithPath: "/a/b.mp3")) && MusicStore.canAdd(URL(fileURLWithPath: "/a/b.M4A")) && !MusicStore.canAdd(URL(fileURLWithPath: "/a/b.mov")) && !MusicStore.canAdd(URL(fileURLWithPath: "/a/b.png")), "")
        let long = "Lo-fi Chill Beats to Relax and Study - Extended Mix", tags = [600, 200, 70, 30].map { MusicLane.tag(long, $0) }
        check("긴 이름은 칸의 절반까지만", tags[0].cut && tags.allSatisfy { $0.width <= 162 } && tags[1].width <= 100 && tags[2].text == 0 && tags[2].icon && !tags[3].icon && !MusicLane.tag("비", 600).cut, "\(tags.map(\.width))")
    }

    static func add(_ m: MovieModel, _ url: URL) async { m.addMusic(url); for _ in 0..<SelfTest.patient(200) where m.incoming != nil { await nap(20) } }

    private static func mixing(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await film(dir), song = dir.appendingPathComponent("잔잔한 오후.m4a"), ding = dir.appendingPathComponent("딩동.wav"), out = dir.appendingPathComponent("music-out.mov")
        try tone(song, 1000, 12, channels: 2, aac: true) { _ in 0.5 }; try tone(ding, 2000, 0.4) { _ in 0.5 }
        let twin = try await film(dir, "music-twin.mov")
        check("점검용 영상은 저마다 다른 파일", Ties.print(twin) != Ties.print(url), "")
        guard let m = await MovieModel.load(url) else { check("음악 점검용 영상", false, ""); return }
        for _ in 0..<SelfTest.patient(200) where !m.listened { await nap(20) }
        check("말하는 동안을 찾음", m.voice == 0 && m.speech.count == 1 && abs(m.speech[0].start - 3) < 0.15 && abs(m.speech[0].end - 5) < 0.15, "\(m.speech)")
        await add(m, song)
        guard let t = m.tune, let s = m.song else { check("음악 넣기", false, ""); return }
        check("음악을 넣으면 영상 길이에 맞음", t.name == "잔잔한 오후" && t.loops && abs(s.seconds - 12) < 0.1 && m.score?.at == 0 && m.score?.length == 10 && m.changed && m.pickedTune == t.id && m.done.count == 1, "\(s.seconds)초")
        check("크게 녹음된 곡은 낮춰서 넣음", abs(s.loud + 9) < 1 && abs(t.level - 0.2) < 0.06 && s.wave.count > 230 && (s.wave.max() ?? 0) == 1, String(format: "%.1fdB → %.2f", s.loud, t.level))
        m.setMusicLevel(1)
        func save(_ q: MovieExport.Quality = .tiny) async throws -> AVAsset { try await MovieExport.run(url, to: out, trim: m.trim, quality: q, muted: m.muted, levels: m.levels, plan: m.reel.plan, music: m.backing); return AVURLAsset(url: out) }
        var a = try await save()
        func size(_ from: Double, _ to: Double, _ hz: Double = 1000) async throws -> Double { try await loud(a, hz, from, to) }
        let full = try await size(1, 2), talk = try await size(3.5, 4.5), voice = try await size(3.5, 4.5, 440), back = try await size(6, 7), tail = try await size(9.6, 9.9), length = try await a.load(.duration).seconds
        check("저장한 영상에서 음악이 들림", abs(full - 0.5) < 0.05 && abs(back - full) < 0.03 && abs(length - 10) < 0.05, String(format: "%.3f %.3f", full, back))
        check("말할 때 작아지고 목소리는 그대로", abs(talk / full - 0.25) < 0.03 && abs(voice - 0.2) < 0.02, String(format: "%.3f, 목소리 %.3f", talk, voice))
        check("끝에서 서서히 작아짐", tail < full * 0.1, String(format: "%.3f", tail))
        // 듣는 것과 저장한 것이 같은지: 미리보기의 소리를 그대로 읽는다.
        if let item = m.player.currentItem {
            let p1 = try await loud(item.asset, 1000, 1, 2, mix: item.audioMix), p2 = try await loud(item.asset, 1000, 3.5, 4.5, mix: item.audioMix)
            check("미리 듣기와 저장한 소리가 같음", abs(p1 - full) < 0.03 && abs(p2 - talk) < 0.03, String(format: "%.3f %.3f", p1, p2))
        }
        m.changeTune { $0.ducks = false }; a = try await save(); let loudTalk = try await size(3.5, 4.5)
        check("줄이지 않게 끄면 그대로", abs(loudTalk - full) < 0.03, String(format: "%.3f", loudTalk))
        // 옮기기, 줄이기
        m.dragMusic(.whole, m.tune!, a: 0, b: 10, by: 2); m.dragMusic(.end, m.tune!, a: 2, b: 10, by: -3)
        a = try await save(); let quiet = try await size(0.5, 1.5), mid = try await size(3, 4), gone = try await size(7.5, 8.5)
        check("시작을 옮기고 끝을 당김", m.tune?.start == 2 && m.tune?.end == 7 && quiet < 0.005 && abs(mid - full) < 0.04 && gone < 0.005, String(format: "%.3f %.3f %.3f", quiet, mid, gone))
        m.dragMusic(.whole, m.tune!, a: 2, b: 7, by: 50); let right = m.tune; m.dragMusic(.end, m.tune!, a: 5, b: 10, by: 9)
        check("영상 밖으로 나가지 않음", right?.start == 5 && right?.end == 10 && m.tune?.end == nil, "\(right?.start ?? -1)")
        while m.done.count > 1 { m.undo() }; m.setMusicLevel(1); m.changeTune { $0.ducks = false }
        // 자르기와 빨리 감기: 음악은 원래 높이로 흐르고, 남긴 영상의 처음에서 시작한다.
        m.edit { m.reel.split(4); m.reel.split(6); m.reel.remove(m.reel.clips[1].id); m.reel.setRate(m.reel.clips[1].id, 2) }
        m.setStart(1)
        a = try await save(); let cut = try await size(0, 1), fast = try await size(3.1, 3.4), l2 = try await a.load(.duration).seconds
        check("자르고 빨리 감아도 음악은 그대로", abs(m.trim.length - 5) < 0.01 && m.score?.at == 1 && m.score?.length == 5 && abs(cut - full) < 0.05 && fast > full * 0.6 && abs(l2 - 5) < 0.05, String(format: "%.3f %.3f %.2f초", cut, fast, l2))
        while m.done.count > 1 { m.undo() }
        check("취소하면 앞의 모습으로", m.reel.isWhole && m.tune?.level == t.level && m.tune?.ducks == true && m.score?.length == 10, "")
        // 끄기와 다시 열기
        m.muted = true; let off = m.tune?.level == 0 && m.levels == [0]; m.muted = false
        check("M은 음악도 함께 끄고 켬", off && m.tune?.level == t.level && m.levels == [1], "\(m.tune?.level ?? -1)")
        m.setLevel(0, 0); check("마이크를 끄면 줄일 까닭이 없음", m.score?.volume(4) == 1, ""); m.setLevel(0, 1)
        m.changeTune { $0.start = 1.5 }
        try? FileManager.default.removeItem(at: song)
        let again = await MovieModel.load(url)
        check("원래 파일을 지우고 다시 열어도 그대로", again?.tune == m.tune && again?.song != nil && again?.score?.at == 1.5 && again?.player.currentItem?.asset is AVComposition, "")
        again?.muted = true; again?.muted = false; check("다시 연 뒤에 끄고 켜도 그 크기", again?.tune?.level == t.level, ""); again?.close()
        // 되풀이
        m.changeTune { $0.start = 0 }; m.setMusicLevel(1); m.changeTune { $0.ducks = false }
        let brief = dir.appendingPathComponent("짧은 곡.wav"); try tone(brief, 1500, 3) { _ in 0.4 }
        await add(m, brief)
        check("음악으로 고르면 짧아도 되풀이", m.tune?.loops == true && m.score?.length == 10 && m.tunes.count == 1, "\(m.score?.length ?? 0)")
        m.changeTune { $0.level = 1; $0.ducks = false }; a = try await save(); let r1 = try await size(1, 2, 1500), r2 = try await size(4, 5, 1500), r3 = try await size(7, 7.8, 1500)
        check("반복하면 끝까지 이어짐", [r1, r2, r3].allSatisfy { abs($0 - 0.4) < 0.04 }, String(format: "%.3f %.3f %.3f", r1, r2, r3))
        // 읽을 수 없는 파일
        let bad = dir.appendingPathComponent("깨진 곡.mp3"); try Data("소리가 아님".utf8).write(to: bad); let had = m.tune; await add(m, bad)
        check("읽을 수 없는 파일은 넣지 않음", m.tune == had && m.incoming == nil, "")
        m.removeMusic(); check("음악 빼기", m.tune == nil && m.pickedTune == nil && !m.changed && m.player.currentItem?.asset is AVURLAsset, "")
        m.undo(); check("뺀 음악 되돌리기", m.tune == had && m.player.currentItem?.asset is AVComposition, ""); m.redo(); m.close()
        // 소리 없는 영상
        guard let q = await MovieModel.load(dir.appendingPathComponent("reel-silent.mov")) else { return }
        await add(q, brief); q.changeTune { $0.loops = true; $0.start = 2 }
        try await MovieExport.run(q.url, to: out, trim: q.trim, quality: .tiny, muted: q.muted, levels: q.levels, plan: q.reel.plan, music: q.backing); a = AVURLAsset(url: out)
        let n1 = try await size(0.5, 1.5, 1500), n2 = try await size(3, 4, 1500), l3 = try await a.load(.duration).seconds
        check("소리 없는 영상에도 넣음", !q.hasSound && q.audible && q.voice == nil && n1 < 0.005 && abs(n2 - 0.4) < 0.04 && abs(l3 - 10) < 0.05, String(format: "%.3f %.3f %.2f초", n1, n2, l3))
        while q.canUndo { q.undo() }; q.close()
        // 정리
        let media = dir.appendingPathComponent("music-media-\(getpid())", isDirectory: true), fm = FileManager.default; try fm.createDirectory(at: media, withIntermediateDirectories: true)
        for f in try fm.contentsOfDirectory(at: MusicStore.folder, includingPropertiesForKeys: nil) where f.pathExtension == "keep" { try fm.removeItem(at: f) }
        guard let w = await MovieModel.load(url) else { return }
        await add(w, ding); let used = w.tune!.file, count = try fm.contentsOfDirectory(atPath: MusicStore.folder.path).filter(MusicStore.valid).count; w.close()
        try fm.copyItem(at: url, to: media.appendingPathComponent("a.mov")); for f in try fm.contentsOfDirectory(at: MusicStore.folder, includingPropertiesForKeys: nil) where f.pathExtension == "keep" { try fm.removeItem(at: f) }
        MusicStore.tidy(media); let fresh = try fm.contentsOfDirectory(atPath: MusicStore.folder.path).count
        MusicStore.tidy(media.appendingPathComponent("없음"), now: Date().addingTimeInterval(200_000)); let unread = try fm.contentsOfDirectory(atPath: MusicStore.folder.path).count
        MusicStore.tidy(media, now: Date().addingTimeInterval(200_000)); let left = try fm.contentsOfDirectory(atPath: MusicStore.folder.path)
        check("쓰지 않는 곡만 하루 뒤에 정리", count > 1 && fresh == count && unread == count && left == [used], "\(count) → \(left)"); try? fm.removeItem(at: media)
    }

    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await film(dir, "music-window.mov"), song = dir.appendingPathComponent("Lo-fi Chill Beats to Relax and Study - Extended Mix.m4a"), calm = dir.appendingPathComponent("잔잔한 오후.wav")
        func swell(_ t: Double) -> Double { 0.12 + 0.3 * abs(sin(t * 1.3)) * abs(cos(t * 0.37)) + 0.08 * abs(sin(t * 7.1)) }
        try tone(song, 700, 14, channels: 2, aac: true, swell); try tone(calm, 700, 14, swell)
        guard let m = await MovieModel.load(url) else { check("음악 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 || !m.listened { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("music-\(n).png")) }
        // 파일을 끌어 온다. 창이 받는 끌기를 그대로 흉내 낸다.
        let board = NSPasteboard.withUniqueName(), usual = MusicDrop.board; MusicDrop.board = board; defer { MusicDrop.board = usual; board.releaseGlobally() }; board.clearContents(); board.writeObjects([song as NSURL])
        let drag = FakeDrag(board, CGPoint(x: 450, y: 400))
        func target(_ v: NSView) -> NSView? { v.registeredDraggedTypes.isEmpty ? v.subviews.lazy.compactMap(target).first : v }
        let to: NSView = target(host) ?? host, d = to as NSDraggingDestination
        let op = d.draggingEntered?(drag) ?? []; _ = d.draggingUpdated?(drag); await nap(350); snap("drop")
        check("끌어 오면 들어갈 자리가 보임", op.contains(.copy) && m.pulling && m.incoming != nil && m.tune == nil, "\(op.rawValue) \(type(of: to))")
        d.draggingExited?(drag); await nap(100); check("나가면 사라짐", m.incoming == nil && !m.pulling, "")
        _ = d.draggingEntered?(drag); _ = d.draggingUpdated?(drag); _ = d.prepareForDragOperation?(drag); let took = d.performDragOperation?(drag) ?? false; d.concludeDragOperation?(drag)
        for _ in 0..<SelfTest.patient(200) where m.incoming != nil || m.tune == nil { await nap(20) }
        await nap(400); snap("dropped"); check("놓으면 들어감", took && m.tune?.name.hasPrefix("Lo-fi") == true && !m.pulling, "")
        board.clearContents(); board.writeObjects([dir.appendingPathComponent("music.mov") as NSURL])
        _ = d.draggingEntered?(drag); await nap(60); check("음악이 아니면 받지 않음", m.incoming == nil && !m.pulling, ""); d.draggingExited?(drag); board.clearContents()
        await add(m, calm); m.setMusicLevel(0.8); m.setZoom(true); await nap(500); snap("dark")
        w.appearance = NSAppearance(named: .aqua); await nap(300); snap("light"); w.appearance = NSAppearance(named: .darkAqua)
        // 아래 여백 14, 단추 줄 24, 간격 12 위가 음악 줄이다.
        var per: Double { 10 / (((m.side == nil ? 900 : 900 - PanelSize.width) - SideRail.width) - JoinButton.room - 14 - 12 - left) }
        let left: CGFloat = 14 + PlayButton.width + 10 + 12, y: CGFloat = StripFoot.height + 17
        func x(_ u: Double) -> CGFloat { left + CGFloat(u) / per }
        func mouse(_ t: NSEvent.EventType, _ px: CGFloat, _ py: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: py), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func pull(_ a: CGFloat, _ b: CGFloat, _ name: String) async {
            mouse(.leftMouseDown, a, y); await nap(20)
            for i in 1...8 { mouse(.leftMouseDragged, a + (b - a) * CGFloat(i) / 8, y); await nap(16) }
            await nap(200); snap(name); mouse(.leftMouseUp, b, y); await nap(250)
        }
        m.seek(6); await nap(100); m.pickedTune = nil; let count = m.done.count
        await pull(x(4), x(6.3), "move"); check("잡아 끌면 시작이 옮겨짐", abs((m.tune?.start ?? 0) - 2.3) < 0.05 && m.tune?.end == nil && m.done.count == count + 1 && m.pickedTune != nil, "\(m.tune?.start ?? -1)")
        await pull(x(9.97), x(7.5), "end"); check("끝을 당기면 줄어듦", abs((m.tune?.end ?? 0) - 7.5) < 0.08 && abs((m.tune?.start ?? 0) - 2.3) < 0.05, "\(m.tune?.end ?? -1)")
        await pull(x(4), x(1.75), "home"); check("처음 가까이에서 붙음", m.tune?.start == 0, "\(m.tune?.start ?? -1)")
        await pull(x(m.tune?.end ?? 10) - 3, x(6.04) - 3, "snap"); check("재생선에 붙음", abs((m.tune?.end ?? 0) - 6) < 0.001, "\(m.tune?.end ?? -1)")
        mouse(.leftMouseDown, x(3), y); mouse(.leftMouseUp, x(3), y); await nap(200)
        _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}", isARepeat: false, keyCode: 51)!); await nap(300)
        check("Delete로 뺌", m.tune == nil && m.zoomOn, ""); m.undo(); await nap(300); check("되돌림", m.tune?.end == 6, "")
        m.pickedTune = m.tune?.id; m.picked = nil; m.pickClip(m.reel.clips[0].id); check("한 번에 하나만 고름", m.pickedTune == nil && m.pickedClip != nil, ""); m.pickClip(nil)
        // 줌 줄: 재생선 가까이를 누르면 재생선에 맞춘다.
        m.edit { m.zooms = [] }; m.seek(5); await nap(150); let lane = y + 17 + 8 + 13
        snap("zoom-empty"); mouse(.leftMouseDown, x(5) + 5, lane); mouse(.leftMouseUp, x(5) + 5, lane); await nap(400)
        let near = m.zooms.first; m.edit { m.zooms = [] }; m.insertZoom(); check("재생선 가까이를 누르면 재생선에 맞음", near != nil && near?.start == m.zooms.first?.start, "\(near?.start ?? -1)"); await nap(300); snap("zoom")
        for (n, on) in [("panel", true), ("panel-add", false)] {
            if !on { m.removeMusic() }
            let p = NSHostingView(rootView: SoundPanel(model: m).frame(width: 235).padding(18).background(Color(nsColor: .windowBackgroundColor))); p.appearance = NSAppearance(named: .darkAqua); p.frame = CGRect(origin: .zero, size: p.fittingSize); await nap(150); EditorTest.snapshot(p, dir.appendingPathComponent("music-\(n).png"))
        }
        // 물결은 들리는 크기와 같게 낮아진다.
        m.undo(); m.changeTune { $0.start = 0; $0.end = nil }
        if let s = m.score { let flat = MusicWave(wave: [Float](repeating: 1, count: 280), seconds: 14, score: s, level: 0.8, skip: 0, width: 800); check("말할 때 물결도 낮아짐", abs(flat.bar(320) / flat.bar(120) - 0.25) < 0.02 && flat.bar(798) < 0.05, "\(flat.bar(120)) \(flat.bar(320))") }
        while m.canUndo { m.undo() }
    }
}
