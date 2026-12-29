@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 가운데 잘라내기와 빨리 감기: 때 계산, 이은 동영상, 내보내기, 시간 줄의 조작.
@MainActor
enum ReelTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }

    /// 1초마다 밝기가 다르고 삐 소리가 나는 10초짜리. 장면은 1초에 하나뿐이라 멈춘 화면을 자르는 것도 본다.
    static func movie(_ url: URL) async throws {
        let w = 640, h = 400, silent = url.deletingLastPathComponent().appendingPathComponent("reel-silent.mov"), wav = url.deletingLastPathComponent().appendingPathComponent("reel.caf")
        for u in [silent, wav, url] { try? FileManager.default.removeItem(at: u) }
        let writer = try MovieWriter(url: silent, width: w, height: h, fps: 60, tracks: [])
        for i in 0..<10 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(CGColor(gray: 0.08 + CGFloat(i) * 0.09, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 1, alpha: 1)); c.fill(CGRect(x: 20 + i * 60, y: 20, width: 40, height: 40))
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        try await writer.finish(at: CMTime(value: 10, timescale: 1))
        // 소리: 440Hz가 이어진다. 빨리 감아도 높이가 같아야 한다.
        do {
            let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!, n = AVAudioFrameCount(480_000), p = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: n)!
            p.frameLength = n
            for i in 0..<Int(n) { p.floatChannelData![0][i] = 0.4 * sinf(Float(i) * 2 * .pi * 440 / 48_000) }
            try AVAudioFile(forWriting: wav, settings: f.settings).write(from: p)
        }
        let mix = AVMutableComposition(), a = AVURLAsset(url: silent), s = AVURLAsset(url: wav), all = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1))
        try mix.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await a.loadTracks(withMediaType: .video)[0], at: .zero)
        try mix.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await s.loadTracks(withMediaType: .audio)[0], at: .zero)
        let e = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!
        e.outputURL = url; e.outputFileType = .mov
        await e.export()
        if let error = e.error { throw error }
        try own(url)
    }
    /// 같은 초에 만든 점검용 영상은 내용까지 똑같아서, 앱이 같은 파일로 알아보고 앞 점검의 편집을 이어받는다. 재생에 쓰이지 않는 칸을 덧붙여 서로 다른 파일로 만든다.
    static func own(_ url: URL) throws {
        let h = try FileHandle(forWritingTo: url); defer { try? h.close() }
        try h.seekToEnd(); try h.write(contentsOf: withUnsafeBytes(of: UInt32(44).bigEndian) { Data($0) } + Data("free".utf8) + Data(UUID().uuidString.utf8))
    }
    private static func grays(_ url: URL, _ at: [Double]) async throws -> [Int] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        var out: [Int] = []
        for t in at { let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image; out.append(Int(EditorTest.pixel(i, i.width / 2, i.height * 3 / 4)[0])) }
        return out
    }
    /// 그때의 장면 번호(0~9). 원본의 장면마다의 밝기와 견준다.
    private static func scenes(_ url: URL, _ at: [Double], like movie: URL) async throws -> [Int] {
        let table = try await grays(movie, (0..<10).map { Double($0) + 0.5 })
        return try await grays(url, at).map { v in table.indices.min { abs(table[$0] - v) < abs(table[$1] - v) }! }
    }
    /// 그 높이의 소리가 얼마나 큰지(0~1).
    private static func loud(_ url: URL, _ hz: Double) async throws -> Double {
        let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a), t = try await a.loadTracks(withMediaType: .audio)
        r.timeRange = CMTimeRange(start: CMTime(value: 1, timescale: 1), duration: CMTime(value: 1, timescale: 1))
        let o = AVAssetReaderAudioMixOutput(audioTracks: t, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        r.add(o); r.startReading(); var v: [Int16] = []
        while let s = o.copyNextSampleBuffer(), let b = s.dataBuffer { var d = [Int16](repeating: 0, count: b.dataLength / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: &d); v += d }
        var x = 0.0, y = 0.0
        for (i, s) in v.enumerated() { let p = Double(i) * 2 * .pi * hz / 48_000; x += Double(s) * cos(p); y += Double(s) * sin(p) }
        return hypot(x, y) * 2 / Double(max(1, v.count)) / 32768
    }
    /// 컴퓨터 소리(두 채널, 440Hz)와 마이크(한 채널, 1000Hz)가 따로 든 영상의 크기 조절.
    static func sound(_ movie: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("sound.mov"), out = dir.appendingPathComponent("sound-out.mov"); try? FileManager.default.removeItem(at: url)
        do {
            let all = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1)), film = AVMutableComposition()
            try film.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: movie).loadTracks(withMediaType: .video)[0], at: .zero)
            for (i, (channels, hz)) in [(2, 440.0), (1, 1000.0)].enumerated() {
                let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: AVAudioChannelCount(channels))!, p = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 480_000)!, file = dir.appendingPathComponent("sound-\(i).caf")
                p.frameLength = 480_000; try? FileManager.default.removeItem(at: file)
                for c in 0..<channels { for j in 0..<480_000 { p.floatChannelData![c][j] = 0.2 * Float(sin(Double(j) * 2 * .pi * hz / 48_000)) } }
                do { try AVAudioFile(forWriting: file, settings: f.settings).write(from: p) }
                try film.addMutableTrack(withMediaType: .audio, preferredTrackID: CMPersistentTrackID(i + 2))!.insertTimeRange(all, of: try await AVURLAsset(url: file).loadTracks(withMediaType: .audio)[0], at: .zero)
            }
            let e = AVAssetExportSession(asset: film, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = url; e.outputFileType = .mov; await e.export()
            guard let m = await MovieModel.load(url) else { check("소리 조절", false, "\(String(describing: e.error))"); return }
            check("컴퓨터 소리와 마이크를 따로 알아봄", m.sounds == ["컴퓨터 소리", "마이크"] && m.levels == [1, 1] && !m.changed && m.player.currentItem?.audioMix == nil, "\(m.sounds)")
            func save() async throws -> (Double, Double) {
                try await MovieExport.run(url, to: out, trim: m.trim, quality: .tiny, muted: m.muted, levels: m.levels, plan: m.reel.plan)
                return (try await loud(out, 440), try await loud(out, 1000))
            }
            let plain = try await save()
            m.beginEdit(); for v in [0.8, 0.5, 0.25] { m.setLevel(0, v) }; m.endEdit(); m.setLevel(1, 2)
            let mixed = try await save()
            check("컴퓨터 소리는 줄이고 마이크는 키움", abs(mixed.0 / plain.0 - 0.25) < 0.04 && abs(mixed.1 / plain.1 - 2) < 0.1 && m.done.count == 2 && m.player.currentItem?.audioMix != nil, String(format: "%.3f→%.3f, %.3f→%.3f", plain.0, mixed.0, plain.1, mixed.1))
            m.edit { m.reel.split(3); m.reel.split(6); m.reel.remove(m.reel.clips[1].id) }
            let cut = try await save()
            check("잘라내도 소리 크기 그대로", abs(cut.0 - mixed.0) < 0.01 && abs(cut.1 - mixed.1) < 0.02 && m.player.currentItem?.audioMix != nil, "\(cut)")
            m.muted = true; let quiet = m.muted; m.muted = false
            check("껐다 켜면 그 크기로 돌아옴", quiet && m.levels == [0.25, 2], "\(m.levels)")
            m.silence(1); let only = m.levels; let again = await MovieModel.load(url)
            check("다시 열어도 소리 크기 그대로", only == [0.25, 0] && again?.levels == only, "\(again?.levels ?? [])"); again?.silence(1)
            check("다시 연 뒤에 켜면 녹음한 크기", again?.levels == [0.25, 1], "\(again?.levels ?? [])"); again?.close()
            let host = NSHostingView(rootView: SoundPanel(model: m).frame(width: 235).padding(18).background(Color(nsColor: .windowBackgroundColor))); host.frame = CGRect(origin: .zero, size: host.fittingSize)
            await nap(200); EditorTest.snapshot(host, dir.appendingPathComponent("sound-panel.png"))
            while m.canUndo { m.undo() }
            check("모두 되돌리면 녹음한 그대로", m.levels == [1, 1] && !m.changed && m.player.currentItem?.audioMix == nil, "\(m.levels)"); m.close()
            check("손상된 값은 쓰지 않음", Loudness.checked([1], count: 2) == [1, 1] && Loudness.checked([.nan, 1], count: 2) == [1, 1] && Loudness.checked([9, 1], count: 2) == [1, 1], "")
        } catch { check("소리 조절", false, "\(error)") }
    }
    /// 0~3초 움직임, 3~9초 멈춤(커서만 깜빡임), 9~12초 움직임, 12~20초 멈춤. 14~15초에 말소리.
    static func calm(dir: URL, check: (String, Bool, String) -> Void) async {
        let gap = CalmMap(pictures: [Calm(start: 0, end: 10), Calm(start: 12, end: 20)], moves: [4, 4.1], voices: [[15, 15.1]])
        check("움직인 때와 말소리를 피해 멈춘 곳을 고름", gap.spans(heard: [true]).map { [$0.start, $0.end].map { ($0 * 10).rounded() / 10 } } == [[0.4, 3.6], [4.6, 9.6], [12.4, 14.6], [15.6, 19.6]] && gap.spans(heard: [false]).count == 3, "\(gap.spans(heard: [true]))")
        let typed = CalmMap.still((0..<20).map { Double($0) }) { abs($0 - $1) > 2 }
        check("천천히 바뀌는 화면은 멈춘 것이 아님", typed.allSatisfy { $0.length <= 2 }, "\(typed.map(\.length))")
        check("잡음 위의 말소리를 알아봄", CalmMap.loud([-60, -61, -60, -59, -30, -32, -60, -60, -61, -60]).count == 2 && CalmMap.loud([Double](repeating: -20, count: 20)).count == 20 && CalmMap.loud([Double](repeating: -120, count: 20)).isEmpty, "")
        let silent = dir.appendingPathComponent("calm-silent.mov"), wav = dir.appendingPathComponent("calm.caf"), url = dir.appendingPathComponent("calm.mov")
        for u in [silent, wav, url] { try? FileManager.default.removeItem(at: u) }
        do {
            let w = 960, h = 600, writer = try MovieWriter(url: silent, width: w, height: h, fps: 60, tracks: [])
            for i in 0..<200 {
                let t = Double(i) / 10, moving = t < 3 || (t >= 9 && t < 12), caret = Int(t * 2) % 2 == 0
                var b: CVPixelBuffer?
                CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
                CVPixelBufferLockBaseAddress(b!, [])
                let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 60 + (moving ? i * 3 : t < 9 ? 90 : 360), y: 200, width: 120, height: 120))
                if caret { c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 700, y: 100, width: 2, height: 20)) }
                CVPixelBufferUnlockBaseAddress(b!, [])
                try await writer.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 10))
            }
            try await writer.finish(at: CMTime(value: 20, timescale: 1))
            do {
                let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!, p = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 960_000)!
                p.frameLength = 960_000
                for i in 0..<960_000 { let t = Double(i) / 48_000; p.floatChannelData![0][i] = Float.random(in: -0.001...0.001) + (t >= 14 && t < 15 ? 0.2 * Float(sin(t * 2 * .pi * 300)) : 0) }
                try AVAudioFile(forWriting: wav, settings: f.settings).write(from: p)
            }
            let film = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: CMTime(value: 20, timescale: 1))
            try film.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
            try film.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await AVURLAsset(url: wav).loadTracks(withMediaType: .audio)[0], at: .zero)
            let e = AVAssetExportSession(asset: film, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = url; e.outputFileType = .mov; await e.export()
            let began = Date()
            guard let m = await MovieModel.load(url) else { check("멈춘 곳 찾기", false, "\(String(describing: e.error))"); return }
            for _ in 0..<SelfTest.patient(400) where !m.looked { await nap(50) }
            let c = m.idle, took = Date().timeIntervalSince(began)
            func near(_ v: Calm, _ a: Double, _ b: Double) -> Bool { abs(v.start - a) < 1 && abs(v.end - b) < 1 && v.start >= a - 0.05 && v.end <= b + 0.05 }
            if c.count != 2 || !near(c[0], 3, 9) || !near(c[1], 15, 20) {
                // GitHub의 Mac에서 어느 장면을 못 읽거나 다르게 읽는지 남긴다. 기준은 바꾸지 않는다.
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.maximumSize = CGSize(width: 480, height: 480)
                var seen: [String] = []
                for await r in g.images(for: (0..<40).map { CMTime(value: $0, timescale: 2) }) {
                    do { let d = CalmMap.gray(try r.image) ?? []; seen.append(String(format: "%.1f:%d", r.requestedTime.seconds, d.isEmpty ? -1 : d.reduce(0) { $0 + Int($1) } / d.count)) } catch { seen.append("\(r.requestedTime.seconds):못 읽음 \(error)") }
                }
                print("INFO  멈춘 곳의 장면 \(seen.joined(separator: " "))")
                if let map = await CalmMap.scan(url, screen: nil, duration: m.duration, moves: []) { print("INFO  다시 찾기 그림 \(map.pictures) 소리 \(map.voices)") } else { print("INFO  다시 찾기 안 됨") }
            }
            check("멈춘 곳을 찾고 말소리는 남김", c.count == 2 && near(c[0], 3, 9) && near(c[1], 15, 20), String(format: "%.1f초 걸림 ", took) + "\(c)" + (c.count == 2 ? "" : " \(String(describing: await CalmMap.scan(url, screen: nil, duration: m.duration, moves: [])))"))
            check("제안만 하고 동영상은 그대로", m.reel.isWhole && !m.changed, "")
            m.pointsCalm = true
            let host = NSHostingView(rootView: VStack(alignment: .leading) { MovieTimeline(model: m).frame(height: 48); CalmButton(model: m) }.padding(20).padding(.top, 14).frame(width: 720).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: host.fittingSize); await nap(400); EditorTest.snapshot(host, dir.appendingPathComponent("calm-point.png"))
            let saved = MovieModel.saved(c); m.hurry()
            check("누르면 멈춘 곳만 빨라짐", m.reel.clips.filter { $0.rate == 4 }.count == 2 && abs(m.reel.total - (20 - saved)) < 0.01 && m.idle.isEmpty && m.done.count == 1 && !m.pointsCalm, "\(m.reel.total)초")
            await nap(400); EditorTest.snapshot(host, dir.appendingPathComponent("calm-done.png"))
            m.undo(); check("한 번에 되돌아감", m.reel.isWhole && m.idle == c, "")
            m.muted = true; check("소리를 끄면 말하던 곳도 멈춘 곳", m.idle.count == 2 && near(m.idle[1], 12, 20), "\(m.idle)"); m.muted = false
            m.edit { m.reel.split(6) }; m.hurry(); check("나눠 둔 조각에서도 빨라짐", m.reel.clips.filter { $0.rate == 4 }.count == 3 && abs(m.reel.total - (20 - saved)) < 0.7, "\(m.reel.clips.map { [$0.start, $0.end, $0.rate] })")
            while m.canUndo { m.undo() }; m.close()
        } catch { check("멈춘 곳 찾기", false, "\(error)") }
    }
    /// 소리의 높이(Hz)와 길이.
    private static func pitch(_ url: URL, from: Double, to: Double) async throws -> Double {
        let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a), t = try await a.loadTracks(withMediaType: .audio)[0]
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000))
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000])
        r.add(o); r.startReading(); var v: [Int16] = []
        while let s = o.copyNextSampleBuffer(), let b = s.dataBuffer { var d = [Int16](repeating: 0, count: b.dataLength / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: &d); v += d }
        let ups = zip(v, v.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(ups) / (Double(max(1, v.count)) / 48_000)
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 때 계산
        var r = Reel(duration: 10)
        r.split(3); r.split(6); let middle = r.clips[1].id
        check("나누기만 하면 동영상은 그대로", r.clips.count == 3 && r.plan.isEmpty && !r.isWhole && r.total == 10, "")
        r.split(3.05); check("너무 짧게는 나누지 않음", r.clips.count == 3 && !r.canSplit(3) && !r.canSplit(6.05), "")
        r.remove(middle)
        check("지우면 뒤가 당겨짐", r.total == 7 && r.joined(8) == 5 && r.source(5) == 8 && r.joined(4.5) == 3 && r.source(3) == 6 && r.source(3, before: true) == 3 && r.cut(after: 0) == 3, "\(r.total)")
        let last = r.clips[1].id; r.setRate(last, 2)
        check("빨리 감으면 짧아짐", r.total == 5 && r.joined(8) == 4 && r.source(4.5) == 9 && r.plan.count == 2, "\(r.total)")
        var off = 0.0; for i in 0...1000 { let t = Double(i) / 100; if !r.isCut(t), t != 3 { off = max(off, abs(r.source(r.joined(t)) - t)) } }
        check("두 때가 서로 맞음", off < 1e-5, "\(off)")
        r.setStart(1); r.setEnd(9)
        check("양 끝을 잘라도 짜임새는 그대로", r.plan.count == 2 && r.window.start == 1 && abs(r.window.length - 3.5) < 1e-9 && r.total == 5, "\(r.window.length)")
        var back = r; back.restore(after: 0)
        check("되살리기", back.clips.count == 3 && back.cut(after: 0) == 0 && back.total == 8, "\(back.total)")
        var j = Reel(duration: 10); j.split(4); j.join(0); check("나눈 곳 붙이기", j.clips.count == 1 && j.isWhole, "")
        var one = Reel(duration: 10); one.remove(one.clips[0].id); check("하나 남은 조각은 지우지 않음", one.clips.count == 1, "")
        var d = Reel(duration: 10); d.split(3); d.split(6); d.dropBefore(7); check("여기부터: 앞 조각을 모두 버림", d.clips.count == 1 && d.clips[0].start == 7, "")
        check("손상된 조각은 버림", Reel(duration: 10, clips: [Clip(start: 5, end: 12)]).isWhole && Reel(duration: 10, clips: [Clip(start: 0, end: 6), Clip(start: 5, end: 9)]).isWhole && Reel(duration: 10, clips: []).isWhole, "")
        // 줌: 지운 곳을 지나도 튀지 않는다.
        let zoom = r.joined(Zoom(start: 2, end: 8, stops: [.init(t: 2, x: 0.2, y: 0.2)])); var jump = 0.0, v = [zoom].view(0)
        for i in 1...600 { let n = [zoom].view(Double(i) / 120); jump = max(jump, abs(n.width - v.width)); v = n }
        check("지운 곳을 지나도 줌이 튀지 않음", jump < 0.03 && zoom.start == 2 && zoom.end == 4, String(format: "%.4f", jump))

        let url = dir.appendingPathComponent("reel.mov")
        do { try await movie(url) } catch { check("자르기 점검용 동영상", false, "\(error)"); return }
        await sound(url, dir: dir, check: check)
        await calm(dir: dir, check: check)
        do {
            // 0~2.5, (2.5~6.5 지움), 6.5~10을 2배로 → 2.5 + 1.75
            var e = Reel(duration: 10); e.split(2.5); e.split(6.5); e.remove(e.clips[1].id); e.setRate(e.clips[1].id, 2)
            let out = dir.appendingPathComponent("reel-out.mov")
            try await MovieExport.run(url, to: out, trim: e.window, quality: .original, muted: false, plan: e.plan)
            let a = AVURLAsset(url: out), length = try await a.load(.duration).seconds, s = try await scenes(out, [0.5, 1.5, 2.3, 2.6, 2.9, 3.5, 4.1], like: url)
            check("가운데를 지우고 빨리 감은 영상", abs(length - 4.25) < 0.05 && s == [0, 1, 2, 6, 7, 8, 9], String(format: "%.2f초 \(s)", length))
            let p1 = try await pitch(out, from: 0.5, to: 2), p2 = try await pitch(out, from: 2.9, to: 4)
            check("빨리 감아도 소리 높이는 그대로", abs(p1 - 440) < 8 && abs(p2 - 440) < 20, String(format: "%.0fHz, %.0fHz", p1, p2))
            // 포인터를 바꾸면 화면은 원본에서, 소리는 본 영상에서 가져온다.
            let dot = PointerShowTest.track(), film = PointerFilm(show: PointerShow(track: dot, images: [nil], look: dot.look!), screen: url, reel: Reel(duration: 10, clips: e.runs))
            try await MovieExport.run(url, to: out, trim: e.window, quality: .original, muted: false, plan: e.plan, pointer: film)
            let l3 = try await AVURLAsset(url: out).load(.duration).seconds, s3 = try await scenes(out, [0.5, 2.3, 2.6, 4.1], like: url), p3 = try await pitch(out, from: 0.5, to: 2), p4 = try await pitch(out, from: 2.9, to: 4)
            check("포인터를 바꿔도 소리와 길이 그대로", abs(l3 - 4.25) < 0.05 && s3 == [0, 2, 6, 9] && abs(p3 - 440) < 8 && abs(p4 - 440) < 20, String(format: "%.2f초 \(s3) %.0fHz %.0fHz", l3, p3, p4))
            e.setStart(1.2); e.setEnd(9.2)
            try await MovieExport.run(url, to: out, trim: e.window, quality: .tiny, muted: true, plan: e.plan)
            let l2 = try await AVURLAsset(url: out).load(.duration).seconds, s2 = try await scenes(out, [0.2, 1.1, 1.4, 1.8, 2.5], like: url)
            check("양 끝도 함께 자르기", abs(l2 - 2.65) < 0.05 && s2 == [1, 2, 6, 7, 8], String(format: "%.2f초 \(s2)", l2))
            let gif = dir.appendingPathComponent("reel.gif"); try await GIF.convert(url, to: gif, trim: e.window, plan: e.plan)
            let n = CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!)
            check("GIF에도 들어감", n == 39, "\(n)장")
        } catch { check("조각 내보내기", false, "\(error)") }
        words(check: check)
        await window(url, dir: dir, check: check)
    }

    /// 실제 화면에서 조각을 지우고 되살리며 깜빡이지 않는지 본다: open build/Peeko.app --args --reel-test <폴더>
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("reel.txt"), atomically: true, encoding: .utf8) }
        let url = dir.appendingPathComponent("reel-live.mov")
        do { try await movie(url) } catch { check("동영상", false, "\(error)"); return }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        // 처음 크기와 실제 창에서의 화살표
        let fit = MovieEditor.opening(m.size, in: NSScreen.main!.visibleFrame.size, kept: MovieEditor.kept), got = w.contentView!.frame.size
        check("정한 크기로 열림", abs(fit.width - got.width) < 1 && abs(fit.height - got.height) < 1 && w.screen!.visibleFrame.contains(w.frame), "\(got) \(m.size)")
        func arrow(_ code: UInt16, _ c: Int, _ f: NSEvent.ModifierFlags = []) async {
            let c = String(UnicodeScalar(c)!)
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f.union([.numericPad, .function]), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(150)
        }
        let t0 = m.time; await arrow(124, 0xF703, .shift); await arrow(124, 0xF703); let t1 = m.time; m.seek(t0); await nap(200)
        check("창에서 화살표가 들음", abs(t1 - t0 - 1 - m.beat) < 0.02, "\(t0) \(t1) \(m.beat)")
        await nap(900); m.muted = true
        func shot() async -> CGImage? { try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 1) }
        func save(_ n: String) async { if let i = await shot() { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 1) } }
        /// 미리보기 가운데의 밝기.
        func gray(_ i: CGImage) -> Int { Int(EditorTest.pixel(i, i.width / 2, i.height * 2 / 3)[0]) }
        m.seek(5.5); await nap(300); m.edit { m.reel.split(3); m.reel.split(6) }; await nap(350); await save("split")
        let before = await shot().map(gray) ?? 0
        m.pickClip(m.reel.clips[1].id); m.removeClip(m.reel.clips[1].id)
        var seen: [Int] = []; for _ in 0..<14 { if let i = await shot() { seen.append(gray(i)) }; await nap(8) }
        await save("cut"); m.seek(8.5); await nap(250); let bright = await shot().map(gray) ?? 0
        check("조각을 지울 때 깜빡이지 않음", before > 60 && seen.allSatisfy { $0 >= before - 6 } && bright > before, "\(before) → \(seen) → \(bright)")
        m.pickClip(m.reel.clips[1].id); m.setRate(m.reel.clips[1].id, 2); m.seek(2.2); await nap(400); await save("fast")
        m.togglePlay(); var times: [Double] = []; for _ in 0..<110 { await nap(16); times.append(m.time) }
        m.togglePlay(); let late = zip(times, times.dropFirst()).filter { $1 == $0 }.count, stuck = times.last ?? 0
        check("이음매에서 멈칫하지 않음", stuck > 7.2 && !times.contains { $0 > 3.05 && $0 < 5.95 }, String(format: "%.2f초까지, 같은 때 %d번", stuck, late))
        m.restore(after: 0); await nap(500); await save("back")
        check("되살림", m.reel.clips.count == 3 && m.reel.cut(after: 0) == 0, "")
        w.close()
        // 멈춘 곳 제안을 실제 창에서 누른다.
        await calm(dir: dir, check: check)
        let quiet = dir.appendingPathComponent("calm.mov")
        MovieEditor.open(quiet)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[quiet] == nil { await nap(50) }
        guard let q = MovieEditor.open[quiet]?.model, let v = NSApp.windows.first(where: { $0.title == quiet.lastPathComponent }) else { check("멈춘 곳 창", false, ""); return }
        for _ in 0..<SelfTest.patient(200) where !q.looked { await nap(50) }
        v.setContentSize(CGSize(width: 720, height: 580)); q.setZoom(true); await nap(500)
        func photo(_ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(v.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("calm-\(n).png"), scale: 2) } }
        await photo("offer"); q.pointsCalm = true; await nap(300); await photo("hover"); q.pointsCalm = false
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            v.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: v.frame.width - SideRail.width - JoinButton.room - 14 - 12 - 130, y: StripFoot.height + TimeRule.room + ZoomLane.height + 8 + 48 + Perch.room - HeadTime.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(30)
        }
        await nap(700); await photo("sped")
        check("실제 창에서 제안을 누르면 빨라짐", q.reel.clips.filter { $0.rate == 4 }.count == 2 && q.idle.isEmpty, "\(q.reel.total)")
        q.undo(); await nap(500); await photo("undone"); while q.canUndo { q.undo() }
        v.close()
    }

    /// 때와 길이를 적는 방식.
    static func words(check: (String, Bool, String) -> Void) {
        let fine = [0, 7.4, 7.46, 59.97, 60, 754.25].map { MovieModel.clock($0, fine: true) }, rough = [0, 7.99, 59.97, 60].map { MovieModel.clock($0, fine: false) }
        check("재생 위치 글", fine == ["0:00.0", "0:07.4", "0:07.4", "0:59.9", "1:00.0", "12:34.2"] && rough == ["0:00", "0:07", "0:59", "1:00"], "\(fine) \(rough)")
        let whole = [20, 13.4, 0.5, 65].map(MovieModel.whole); check("전체 길이 글", whole == ["20초", "13.4초", "0.5초", "1:05"], "\(whole)")
        check("좁은 줄의 가운데에서만 제안을 줄임", TimeInfo.tight(true, 250, 230, 12) && !TimeInfo.tight(true, 400, 230, 12) && !TimeInfo.tight(false, 100, 230, 12), "")
        let left = [0, 300, 595].map { Perch.left($0, 90, 600) }; check("때가 줄 밖으로 나가지 않음", left == [0, 255, 510], "\(left)")
    }

    private static func window(_ url: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        MovieNote.setClicks([ClickSpot(t: 1.5, x: 0.2, y: 0.3), ClickSpot(t: 8, x: 0.8, y: 0.6)], url)
        guard let m = await MovieModel.load(url) else { check("조각 편집 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(40) where m.thumbs.count < 12 { await nap(50) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("reel-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let s = find(host, MovieStage.Screen.self) else { check("미리보기", false, ""); return }
        func ticks(_ n: Int) async { for _ in 0..<n { s.tick(); await nap(16) } }
        let shades = m.thumbs.map { Int(EditorTest.pixel($0, $0.width / 2, $0.height * 3 / 4)[0]) }
        check("썸네일이 그때의 장면", zip(shades, shades.dropFirst()).allSatisfy { $0 <= $1 } && Set(shades).count >= 9, "\(shades)")
        m.setZoom(true); m.seek(4); await nap(350); snap("scissors")
        // 시간 줄은 재생 단추와 간격(10) 오른쪽, 손잡이(12) 안쪽이다.
        var per: Double { 10 / (((m.side == nil ? 900 : 900 - PanelSize.width) - SideRail.width) - JoinButton.room - 14 - 12 - left) }
        let left: CGFloat = 14 + PlayButton.width + 10 + 12, y: CGFloat = StripFoot.height + TimeRule.room + 26 + 8 + 24
        func x(_ u: Double) -> CGFloat { left + CGFloat(u) / per }
        func mouse(_ t: NSEvent.EventType, _ px: CGFloat, _ py: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: py), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func click(_ px: CGFloat, _ py: CGFloat) async { mouse(.leftMouseDown, px, py); await nap(20); mouse(.leftMouseUp, px, py); await nap(380) }
        func drag(_ a: CGFloat, _ b: CGFloat, hold: String? = nil) async {
            mouse(.leftMouseDown, a, y); await nap(20)
            for i in 1...8 { mouse(.leftMouseDragged, a + (b - a) * CGFloat(i) / 8, y); await nap(16) }
            if let hold { await nap(200); snap(hold) }
            mouse(.leftMouseUp, b, y); await nap(150)
        }
        func key(_ c: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = []) async { _ = w.press(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(350) }
        await click(x(5), y)
        check("조각이 하나면 누르면 위치만 옮김", m.pickedClip == nil && abs(m.time - 5) < 0.05, String(format: "%.2f", m.time))
        await drag(x(5), x(4), hold: "bubble")
        check("끌면 재생 위치가 따라옴", abs(m.time - 4) < 0.05 && !m.canUndo == false, String(format: "%.2f", m.time))
        m.seek(4); await nap(100)
        // 때를 잡아 끌면 재생선이 따라오고, 끝에서는 줄 안쪽에 머문다.
        let high = y + 24 + Perch.room - HeadTime.height / 2, was = m.done.count
        mouse(.leftMouseDown, x(4) - 20, high); await nap(20)
        for i in 1...8 { mouse(.leftMouseDragged, x(4) - 20 + (x(6) - x(4)) * CGFloat(i) / 8, high); await nap(16) }
        snap("grab"); mouse(.leftMouseUp, x(6) - 20, high); await nap(150)
        check("재생선의 때를 잡아 끌기", abs(m.time - 6) < 0.06 && m.reel.clips.count == 1 && m.done.count == was, String(format: "%.2f", m.time))
        m.seek(9.98); await nap(250); snap("end"); m.seek(0); await nap(250); snap("start")
        // 재생하고 멈출 때 숫자가 제자리에 있는지. 알약 안에서 처음 나오는 짙은 점이 숫자의 왼쪽이다.
        func digits(_ at: CGFloat) -> CGFloat? {
            guard let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: r); let k = CGFloat(r.pixelsWide) / host.bounds.width; var inside = 0
            for px in Int((at - 20) * k)..<min(r.pixelsWide, Int((at + 80) * k)) {
                let c = (-4...4).map { r.colorAt(x: px, y: Int((host.bounds.height - high) * k) + $0)?.usingColorSpace(.sRGB)?.redComponent ?? 0 }
                if c.allSatisfy({ $0 > 0.9 }) { inside += 1 } else if inside > 5, c.contains(where: { $0 < 0.5 }) { return CGFloat(px) / k - at } else if inside <= 5 { inside = 0 }
            }
            return nil
        }
        for (n, u) in [("가운데", 4.0), ("오른쪽 끝", 9.6), ("왼쪽 끝", 0.12)] {
            // 끝에서는 때가 줄 안쪽에 머물고 재생선만 나아간다. 숫자가 화면에서 움직인 거리는 재생선이 간 거리를 넘거나 거꾸로 갈 수 없다.
            // 재생선이 나아가도 찾기 시작하는 곳은 그대로 둔다. 끝에서는 알약이 머물러 첫 숫자를 지나칠 수 있다.
            func look() -> (line: CGFloat, digit: CGFloat, found: Bool) { let d = digits(x(u)); return (x(m.time), x(u) + (d ?? 0), d != nil) }
            /// 알약이 자리를 잡을 때까지 본다.
            func settled() async -> (line: CGFloat, digit: CGFloat, found: Bool) { var p = look(); for _ in 0..<SelfTest.patient(5) { await nap(80); let n = look(); if n.found, n.line == p.line, n.digit == p.digit { return n }; p = n }; return p }
            m.seek(u); await nap(400); let rest = await settled(); snap("rest-\(u)"); m.togglePlay(); await nap(60); let run = look(); m.stopPlaying(); await nap(400); let back = await settled(); snap("back-\(u)")
            func steady(_ p: (line: CGFloat, digit: CGFloat, found: Bool)) -> Bool {
                let line = p.line - rest.line, digit = p.digit - rest.digit
                return p.found && digit > (u == 4 ? line : 0) - 1.1 && digit < line + 1.1
            }
            check("재생하고 멈출 때 숫자가 튀지 않음 (\(n))", rest.found && steady(run) && steady(back), String(format: "처음 %+.2f, 찾음 \(rest.found) \(run.found) \(back.found), 재생선 +%.1f +%.1f, 숫자 %+.1f %+.1f", rest.digit - x(u), run.line - rest.line, back.line - rest.line, run.digit - rest.digit, back.digit - rest.digit))
        }
        m.seek(4); await nap(250)
        await click(x(4) + 44, high)
        check("가위를 누르면 나뉨", m.reel.clips.count == 2 && abs((m.reel.clips.first?.end ?? 0) - 4) < 0.05, "\(m.reel.clips.map(\.end))")
        m.seek(7); await nap(100); await key("s", 1)
        check("S로 나누기", m.reel.clips.count == 3 && m.player.currentItem?.asset is AVURLAsset, "\(m.reel.clips.count)")
        guard m.reel.clips.count == 3 else { return }
        await click(x(5.5), y); snap("picked")
        check("누르면 조각을 고름", m.pickedClip == m.reel.clips[1].id && m.picked == nil, "")
        check("고르면 조각 패널이 따라옴", m.side == .clip, ""); m.toggle(.clip); await nap(400)
        await click(x(5.6), y); check("직접 닫은 조각 패널은 필름을 눌러도 닫힌 채", m.side == nil && m.pickedClip != nil, "")
        m.toggle(.clip); await nap(400)
        let old = m.player; await ticks(3)
        await key("\u{8}", 51); await ticks(30); snap("cut")
        check("Delete로 지우고 뒤가 당겨짐", m.reel.clips.count == 2 && abs(m.reel.total - 7) < 0.02 && m.player !== old && m.pickedClip == nil, "\(m.reel.total)")
        await click(x(5), y)
        check("지운 뒤에도 누른 곳이 맞음", m.pickedClip == m.reel.clips[1].id && abs(m.time - 8) < 0.06 && abs(m.player.currentTime().seconds - 5) < 0.06, String(format: "%.2f, %.2f", m.time, m.player.currentTime().seconds))
        if let id = m.pickedClip { m.setRate(id, 2) }; await ticks(30); snap("fast")
        check("2배로 짧아짐", abs(m.reel.total - 5.5) < 0.02 && m.changed, "\(m.reel.total)")
        // 재생: 이음매를 지나 끝까지 간다.
        m.seek(3.5); await ticks(12); m.togglePlay(); var seen: [Double] = []
        for i in 0..<170 { if i == 30 { snap("playing") }; s.tick(); await nap(16); if m.playing { seen.append(m.time) } }
        let hole = seen.filter { $0 > 4.05 && $0 < 6.95 }.count
        check("지운 곳을 건너뛰고 끝에서 멈춤", hole == 0 && seen.contains { $0 > 9 } && !m.playing && abs(m.player.currentTime().seconds - m.trim.end) < 0.1, String(format: "%.2f초에서 멈춤, 지운 곳 %d번", m.player.currentTime().seconds, hole))
        // 줌 칸은 이은 때에서 움직인다.
        if let z = m.zooms.last { let a = m.reel.joined(z).start; m.edit { m.drag(z, .whole, by: -0.3) }; check("줌도 이은 때로 옮김", abs(m.reel.joined(m.zooms.last!).start - a + 0.3) < 0.02, "") ; m.undo() }
        // 되살리기 단추
        m.pickClip(nil); await click(x(4), y + 24 + 1)
        check("이음매를 누르면 되살아남", m.reel.clips.count == 3 && m.reel.cut(after: 0) < 0.01, "\(m.reel.clips.count)")
        await key("z", 6, .command)
        check("되돌리기", m.reel.clips.count == 2 && abs(m.reel.total - 5.5) < 0.02, "\(m.reel.clips.count)")
        // 양 끝은 한 번의 끌기가 취소 한 번
        let before = m.reel; await drag(x(0) - 5, x(1) - 5, hold: "trim")
        check("왼쪽 손잡이로 자르기", abs(m.reel.clips[0].start - 1) < 0.03 && m.trim.start > 0.9, String(format: "%.2f", m.reel.clips[0].start))
        m.undo(); check("자르기도 한 번에 되돌림", m.reel == before, "")
        let steps = m.done.count; await drag(x(0) - 9, x(0) - 9); check("손잡이를 누르기만 하면 그대로", m.reel == before && m.done.count == steps, "")
        // 단추를 뺀 뒤에도 [ 와 ] 는 듣는다.
        m.seek(1); await nap(80); await key("[", 33); m.seek(9); await nap(80); await key("]", 30)
        check("[ 와 ] 로 앞뒤 자르기", abs(m.reel.clips[0].start - 1) < 0.05 && abs(m.reel.clips.last!.end - 9) < 0.05, "\(m.reel.clips[0].start)~\(m.reel.clips.last!.end)"); snap("trimmed")
        m.undo(); m.undo(); check("키로 자른 것도 되돌림", m.reel == before, "")
        w.appearance = NSAppearance(named: .aqua); m.pickClip(m.reel.clips[0].id); await nap(350); snap("light")
        let kept = m.reel, again = await MovieModel.load(url)
        check("다시 열어도 조각 그대로", again?.reel == kept && again?.player.currentItem?.asset is AVComposition, ""); again?.close()
        while m.canUndo { m.undo() }
        check("모두 되돌리면 원본", m.reel.isWhole && m.player.currentItem?.asset is AVURLAsset, "")
    }
}
