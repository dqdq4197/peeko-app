@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 여러 영상을 이어 붙이기: 때 옮기기, 크기가 다른 화면과 소리, 순서 바꾸기, 저장과 다시 열기.
@MainActor
enum JoinTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    /// 1초마다 색이 바뀌고 한 높이의 소리가 나는 영상.
    static func movie(_ url: URL, _ w: Int, _ h: Int, _ colors: [CGColor], hz: Double?, channels: Int = 1) async throws {
        let silent = url.deletingLastPathComponent().appendingPathComponent("join-silent-\(UUID().uuidString).mov"), wav = silent.deletingPathExtension().appendingPathExtension("caf")
        defer { for u in [silent, wav] { try? FileManager.default.removeItem(at: u) } }
        try? FileManager.default.removeItem(at: url)
        let writer = try MovieWriter(url: silent, width: w, height: h, fps: 60, tracks: [])
        for i in 0..<colors.count * 10 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(colors[i / 10]); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 10))
        }
        let long = CMTime(value: CMTimeValue(colors.count), timescale: 1)
        try await writer.finish(at: long)
        guard let hz else { try FileManager.default.moveItem(at: silent, to: url); try ReelTest.own(url); return }
        do {
            let n = colors.count * 48_000, f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: AVAudioChannelCount(channels))!, p = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
            p.frameLength = AVAudioFrameCount(n)
            for c in 0..<channels { for i in 0..<n { p.floatChannelData![c][i] = 0.3 * sinf(Float(i % 48_000) * 2 * .pi * Float(hz) / 48_000) } }
            try AVAudioFile(forWriting: wav, settings: f.settings).write(from: p)
        }
        let mix = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: long)
        try mix.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
        try mix.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await AVURLAsset(url: wav).loadTracks(withMediaType: .audio)[0], at: .zero)
        let e = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = url; e.outputFileType = .mov
        await e.export(); if let error = e.error { throw error }
        try ReelTest.own(url)
    }
    /// 그때 한 점의 색.
    static func pixel(_ url: URL, _ t: Double, _ x: Double = 0.5, _ y: Double = 0.5) async throws -> [Int] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        return EditorTest.pixel(i, Int(Double(i.width) * x), Int(Double(i.height) * y)).prefix(3).map { Int($0) }
    }
    static func near(_ a: [Int], _ b: [Int], _ d: Int = 24) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= d } }
    /// from부터 0.6초 동안 그 높이의 소리가 얼마나 큰지.
    static func loud(_ url: URL, _ hz: Double, _ from: Double) async throws -> Double {
        let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a), t = try await a.loadTracks(withMediaType: .audio)
        guard !t.isEmpty else { return 0 }
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(value: 360, timescale: 600))
        let o = AVAssetReaderAudioMixOutput(audioTracks: t, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        r.add(o); r.startReading(); var v: [Int16] = []
        while let s = o.copyNextSampleBuffer(), let b = s.dataBuffer { var d = [Int16](repeating: 0, count: b.dataLength / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: &d); v += d }
        var x = 0.0, y = 0.0
        for (i, s) in v.enumerated() { let p = Double(i) * 2 * .pi * hz / 48_000; x += Double(s) * cos(p); y += Double(s) * sin(p) }
        return hypot(x, y) * 2 / Double(max(1, v.count)) / 32768
    }
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    static let red = [217, 38, 38], green = [38, 179, 64], blue = [38, 77, 217], gold = [230, 179, 38]
    private static func color(_ c: [Int]) -> CGColor { rgb(Double(c[0]) / 255, Double(c[1]) / 255, Double(c[2]) / 255) }
    private static func wait(_ m: MovieModel) async { await m.joinWork?.value; await nap(60) }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let work = dir.appendingPathComponent("join", isDirectory: true), was = (Ties.folder, RawStore.folder, MusicStore.folder, Joined.folder), defaults = MovieModel.defaults
        try? FileManager.default.removeItem(at: work); MovieModel.defaults = nil; Listen.silent = true
        func on(_ n: String) { let d = work.appendingPathComponent(n, isDirectory: true); try? FileManager.default.createDirectory(at: d.appendingPathComponent("media"), withIntermediateDirectories: true); Ties.folder = d.appendingPathComponent("notes"); RawStore.folder = d.appendingPathComponent("originals"); MusicStore.folder = d.appendingPathComponent("music"); Joined.folder = d.appendingPathComponent("joined") }
        on("mac")
        defer { (Ties.folder, RawStore.folder, MusicStore.folder, Joined.folder) = was; MovieModel.defaults = defaults; Listen.silent = false }
        times(check)
        do {
            let media = work.appendingPathComponent("mac/media"), a = media.appendingPathComponent("첫 화면.mov"), b = media.appendingPathComponent("결제 화면.mov"), c = media.appendingPathComponent("휴대폰.mov")
            try await movie(a, 640, 400, [color(red), color(green), color(red), color(green)], hz: 440)
            try await movie(b, 640, 400, [color(blue), color(gold)], hz: 1000)
            try await movie(c, 300, 600, [color(gold), color(gold)], hz: nil)
            try await joining(a, b, work, check)
            try await fitting(a, c, work, check)
            try await order(a, b, work, check)
            try await hands(a, b, c, dir, check)
            try await pack(a, b, work, check, on)
        } catch { check("이어 붙이기", false, "\(error)") }
    }

    /// 파일 없이 때만 셈해 본다.
    private static func times(_ check: (String, Bool, String) -> Void) {
        let name = String(repeating: "a", count: 32) + ".mov", s = Stock(own: 10)
        let (t, move) = s.adding(Splice(file: name, start: 0, end: 4), at: 6)
        check("가운데에 끼우면 뒤가 밀림", s.isPlain && !t.isPlain && t.duration == 14 && t.edges == [6, 10] && move.time(5) == 5 && move.time(6) == 10 && move.time(6, before: true) == 6 && move.time(10) == 14, "\(t.at)")
        let (back, away) = t.removing(1)
        check("빼면 처음으로 돌아옴", back.isPlain && back == s && away.time(12) == 8 && away.time(8) == nil, "\(back.all)")
        let (turned, turn) = t.ordering([6...10, 0...6, 10...14]), (again, _) = turned.ordering([4...10, 0...4, 10...14])
        check("순서를 바꾸고 되돌리면 그대로", turned.all.map(\.start) == [0, 0] && turn.time(7) == 1 && turn.time(1) == 5 && again.at == t.at && again.all.map(\.file) == t.all.map(\.file), "\(turned.all) \(again.all)")
        check("손상된 값이면 이어 붙이지 않은 것으로 봄", Stock(own: 10, [Splice(file: "../x.mov", start: 0, end: 4)]).isPlain && Stock(own: 10, [Splice(start: 0, end: 40)]).isPlain && Stock(own: 10, []).isPlain, "")
        var w = MovieNote.Work(); w.clips = [Clip(start: 0, end: 10)]
        w.zooms = [Zoom(start: 7, end: 9, scale: 2, stops: [.init(t: 7, x: 0.3, y: 0.3)]), Zoom(start: 5, end: 6.8, scale: 2, stops: [.init(t: 5, x: 0.6, y: 0.6)])].sorted { $0.start < $1.start }
        w.captions = [Caption(words: [.init("앞", 5, 5.5), .init("뒤", 6.5, 7)])]; w.effects = [Effect(file: "x", name: "x", at: 8)]
        w.move(move, from: s)
        check("줌과 자막, 효과음이 제 장면을 따라감", w.zooms.map(\.start) == [5, 11] && w.zooms[0].end == 6 && w.captions?.map { $0.words[0].start } == [5, 10.5] && w.effects?.first?.at == 12, "\(w.zooms.map { [$0.start, $0.end] }) \(w.captions ?? [])")
        var late = MovieNote.Work(); late.zooms = [Zoom(start: 5, end: 9, scale: 2, stops: [.init(t: 5, x: 0.2, y: 0.2), .init(t: 5.5, x: 0.4, y: 0.4), .init(t: 8, x: 0.8, y: 0.8)])]; late.move(move, from: s)
        check("두 영상에 걸친 줌은 더 많이 걸친 쪽으로", late.zooms.first.map { $0.start == 10 && $0.end == 13 && $0.stops.map(\.t) == [10, 12] && $0.stops[0].x == 0.4 } == true, "\(late.zooms)")
        let r = Reel(duration: 14, clips: [Clip(start: 2, end: 12)], edges: [6, 10])
        check("조각은 두 영상에 걸치지 않음", r.clips.map(\.start) == [2, 6, 10] && !r.canJoin(0) && r.plan.isEmpty, "\(r.clips.map { [$0.start, $0.end] })")
        check("소리는 같은 것끼리 한 줄에", Piece.lanes([1], onto: [2, 1]).map == [1] && Piece.lanes([2, 1], onto: [2]).all == [2, 1] && Piece.lanes([1], onto: [2]).map == [0] && Piece.lanes([2], onto: []).all == [2], "")
    }

    private static func joining(_ a: URL, _ b: URL, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(a) else { check("이어 붙일 영상 열기", false, ""); return }
        defer { m.close() }
        let first = m.now
        m.join([b]); await wait(m)
        check("뒤에 이어 붙임", abs(m.duration - 6) < 0.05 && m.reel.clips.count == 2 && m.pickedClip == m.reel.clips[1].id && abs(m.time - 4) < 0.02 && m.changed && m.joining == nil, "\(m.duration) \(m.reel.clips)")
        check("크기가 같으면 화면을 다시 맞추지 않음", m.deck.item?.videoComposition == nil && m.holes.all.isEmpty && m.sounds == ["소리"], "\(m.sounds)")
        let out = work.appendingPathComponent("joined.mov"); try await m.render(to: out)
        let shots = try await [pixel(out, 0.5), pixel(out, 1.5), pixel(out, 4.5), pixel(out, 5.5)]
        check("저장한 화면이 차례대로", near(shots[0], red) && near(shots[1], green) && near(shots[2], blue) && near(shots[3], gold), "\(shots)")
        let tone = try await [loud(out, 440, 2.2), loud(out, 1000, 2.2), loud(out, 440, 4.2), loud(out, 1000, 4.2)]
        check("소리도 차례대로", tone[0] > 0.2 && tone[1] < 0.02 && tone[2] < 0.02 && tone[3] > 0.2, "\(tone)")
        let h = Holes(all: [.init(from: 4, to: 6, rect: CGRect(x: 0.3, y: 0, width: 0.4, height: 1))], end: 9), tail = Holes(all: h.all, end: 6)
        check("모양은 제 영상에서만, 맨 끝은 마지막 모양", h.at(4, view: .unit) != nil && h.at(6, view: .unit) == nil && h.at(3.99, view: .unit) == nil && tail.at(6, view: .unit) != nil, "")
        let long = try await AVURLAsset(url: out).load(.duration).seconds
        check("길이가 두 영상을 더한 것과 같음", abs(long - 6) < 0.06, "\(long)")
        m.undo()
        check("취소하면 처음 그대로", m.now == first && m.stock.isPlain && !m.changed && abs(m.duration - 4) < 0.05 && m.reel.isWhole, "\(m.stock.all)")
        m.redo()
        check("다시 하면 이어 붙은 채로", !m.stock.isPlain && m.reel.clips.count == 2 && abs(m.duration - 6) < 0.05, "")
        m.setLevel(0, 0.5); m.insertZoom(); m.keep(); MovieNote.flush()
        let again = await MovieModel.load(a)
        check("다시 열어도 이어져 있음", again?.now == m.now && again.map { abs($0.duration - 6) < 0.05 && $0.reel.clips.count == 2 && $0.levels == [0.5] } == true, "\(String(describing: again?.stock.all))"); again?.close()
        m.removeClip(m.reel.clips[1].id)
        check("빼면 자리까지 없어지고 원본은 남음", m.stock.isPlain && abs(m.duration - 4) < 0.05 && FileManager.default.fileExists(atPath: b.path), "\(m.stock.all)")
        m.undo(); m.keep(); MovieNote.flush()
        check("쓰고 있는 영상은 정리하지 않음", { Joined.tidy(now: Date().addingTimeInterval(200_000)); return (try? FileManager.default.contentsOfDirectory(atPath: Joined.folder.path).count) == 1 }(), "")
        let gone = Joined.folder.appendingPathExtension("off"); try FileManager.default.moveItem(at: Joined.folder, to: gone)
        let less = await MovieModel.load(a)
        check("파일이 사라졌으면 그 자리만 빼고 엶", less.map { $0.stock.isPlain && abs($0.duration - 4) < 0.05 && $0.levels == [0.5] } == true, ""); less?.close()
        try FileManager.default.moveItem(at: gone, to: Joined.folder)
        while m.canUndo { m.undo() }; m.keep(); MovieNote.flush()
    }

    private static func fitting(_ a: URL, _ c: URL, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(a) else { check("크기가 다른 영상", false, ""); return }
        defer { m.close() }
        m.join([c]); await wait(m)
        // 300×600을 640×400에 맞추면 폭 200, 가운데 31%만 찬다.
        let h = m.holes.all.first?.rect ?? .zero, part = m.source(of: m.reel.clips[1])
        check("모두 보이게 가운데에 놓음", abs(h.width - 200.0 / 640) < 0.001 && h.height == 1 && abs(h.midX - 0.5) < 0.001 && part?.odd == true && part?.name == "휴대폰" && m.deck.item?.videoComposition != nil, "\(h)")
        let out = work.appendingPathComponent("fit.mov"); try await m.render(to: out)
        let size = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)[0].load(.naturalSize), mid = try await pixel(out, 5), side = try await pixel(out, 5, 0.1), whole = try await pixel(out, 0.5, 0.1)
        check("첫 영상의 크기로 저장하고 남는 곳은 검음", size == CGSize(width: 640, height: 400) && near(mid, gold) && near(side, [0, 0, 0]) && near(whole, red), "\(size) \(mid) \(side) \(whole)")
        m.edit { m.stage.backdrop = Drawing.solid; m.stage.solidColor = [0, 0.6, 0.9, 1]; m.stage.shadow = 0; m.stage.padding = 0.1 }
        let dressed = work.appendingPathComponent("fit-backdrop.mov"); try await m.render(to: dressed)
        let sky = [0, 153, 230], left = try await pixel(dressed, 5, 0.25), core = try await pixel(dressed, 5), full = try await pixel(dressed, 0.5, 0.25)
        check("배경이 있으면 남는 곳을 배경이 채움", near(left, sky, 30) && near(core, gold) && near(full, red), "\(left) \(core) \(full)")
        let gif = work.appendingPathComponent("fit.gif"); let make = m.gifRecipe(); try await Task.detached { try await make(gif) }.value
        let src = CGImageSourceCreateWithURL(gif as CFURL, nil)!, last = CGImageSourceCreateImageAtIndex(src, CGImageSourceGetCount(src) - 1, nil)!
        let edge = EditorTest.pixel(last, last.width / 4, last.height / 2).prefix(3).map { Int($0) }, heart = EditorTest.pixel(last, last.width / 2, last.height / 2).prefix(3).map { Int($0) }
        check("GIF도 같은 모습", near(edge, sky, 30) && near(heart, gold, 30), "\(edge) \(heart)")
        let host = NSHostingView(rootView: MovieStage(model: m).frame(width: 640, height: 420)), win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 420), styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host; m.seek(5); await nap(500)
        func screens(_ v: NSView) -> [MovieStage.Screen] { (v as? MovieStage.Screen).map { [$0] } ?? v.subviews.flatMap(screens) }
        let s = screens(host).first; s?.tick()
        check("미리보기에서도 그 모양만 남김", s?.hole.map { abs($0.width - 200.0 / 640) < 0.002 } == true, "\(String(describing: s?.hole))")
        m.seek(1); await nap(120); s?.tick()
        check("다른 영상으로 가면 틀을 다 채움", s?.hole == nil, "\(String(describing: s?.hole))")
        win.contentView = nil
        m.setFills(1, true)
        let filled = work.appendingPathComponent("fill.mov"); try await m.render(to: filled)
        let now = try await pixel(filled, 5, 0.25)
        check("꽉 채우기를 고르면 잘라서 채움", m.holes.all.isEmpty && near(now, gold) && m.source(of: m.reel.clips[1])?.fills == true, "\(now)")
        while m.canUndo { m.undo() }; m.keep(); MovieNote.flush()
    }

    private static func order(_ a: URL, _ b: URL, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(a) else { check("순서 바꾸기", false, ""); return }
        defer { m.close() }
        m.seek(3); m.insertZoom(); let zoom = m.zooms.first
        let g = m.gate(1.5, near: 0.2)
        check("조각 안을 가리키면 그 자리를 벌림", g == .init(at: 1.5, index: 1, inside: true) && m.gate(0.1, near: 0.2) == .init(at: 0, index: 0) && m.gate(3.9, near: 0.2).index == 1, "\(g)")
        m.join([b], at: g); await wait(m)
        func at(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }
        let parts = Tape.parts(CMTimeRange(start: at(1), end: at(5)), at: [0, 1, 3.5, 1.5, 5].map(at)).map { [$0.start.seconds, $0.end.seconds] }
        check("저장할 때 이은 곳을 넘어 읽지 않음", parts == [[1, 1.5], [1.5, 3.5], [3.5, 5]], "\(parts)")
        check("가운데에 끼움", m.reel.clips.map { ($0.start * 10).rounded() / 10 } == [0, 1.5, 3.5] && abs(m.duration - 6) < 0.05 && m.pickedClip == m.reel.clips[1].id, "\(m.reel.clips.map(\.start))")
        check("줌은 제 장면을 따라감", m.zooms.first?.id == zoom?.id && abs((m.zooms.first?.start ?? 0) - (zoom?.start ?? 0) - 2) < 0.05, "\(zoom?.start ?? 0) → \(m.zooms.first?.start ?? 0)")
        let out = work.appendingPathComponent("middle.mov"); m.edit { m.zooms = [] }; try await m.render(to: out)
        let shots = try await [pixel(out, 0.5), pixel(out, 1.2), pixel(out, 2), pixel(out, 3), pixel(out, 3.7), pixel(out, 4.5)]
        check("끼운 화면이 제때 나옴", near(shots[0], red) && near(shots[1], green) && near(shots[2], blue) && near(shots[3], gold) && near(shots[4], green) && near(shots[5], red), "\(shots)")
        m.undo()
        let was = m.now, id = m.reel.clips[2].id; m.moveClip(2, to: 0)
        check("뒤 조각을 맨 앞으로", m.reel.clips.first?.id == id && abs(m.reel.clips[1].start - 2.5) < 0.05 && abs((m.zooms.first?.start ?? 9) - ((zoom?.start ?? 0) - 1.5)) < 0.05 && m.time < 0.02, "\(m.reel.clips.map(\.start)) \(m.zooms.map(\.start))")
        let turned = work.appendingPathComponent("turned.mov"); m.edit { m.zooms = [] }; try await m.render(to: turned)
        let seen = try await [pixel(turned, 0.2), pixel(turned, 1), pixel(turned, 2), pixel(turned, 3), pixel(turned, 4.2), pixel(turned, 5)]
        check("옮긴 차례대로 저장됨", near(seen[0], green) && near(seen[1], red) && near(seen[2], green) && near(seen[3], red) && near(seen[4], blue) && near(seen[5], gold), "\(seen)")
        m.undo(); m.undo()
        check("취소하면 옛 차례", m.now == was, "")
        m.moveClip(1, to: 2); m.moveClip(1, to: 2); m.moveClip(1, to: 2)
        check("몇 번 옮겨도 조각과 길이가 그대로", m.reel.clips.count == 3 && abs(m.duration - 6) < 0.05 && abs(m.reel.total - 6) < 0.05, "\(m.reel.clips.map(\.start))")
        while m.canUndo { m.undo() }; m.keep(); MovieNote.flush()
    }

    /// 창에서 누르고, 끌어 넣고, 끌어 옮긴다.
    private static func hands(_ a: URL, _ b: URL, _ c: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(a) else { check("이어 붙이기 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 960, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("join-\(n).png")) }
        var y: CGFloat { host.bounds.height - m.strip.midY }
        func x(_ u: Double) -> CGFloat { m.strip.minX + m.ruler(m.strip.width).x(u) }
        func mouse(_ t: NSEvent.EventType, _ px: CGFloat, _ py: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: py), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        var held = 0.0
        func drag(_ p: CGFloat, _ q: CGFloat, hold: String? = nil) async {
            mouse(.leftMouseDown, p, y); await nap(20)
            for i in 1...10 { mouse(.leftMouseDragged, p + (q - p) * CGFloat(i) / 10, y); await nap(16) }
            if let hold { await nap(320); snap(hold); held = m.drift((m.zooms.first?.start ?? 0) + 1) }
            mouse(.leftMouseUp, q, y); await nap(450)
        }
        func click(_ px: CGFloat) async { mouse(.leftMouseDown, px, y); await nap(20); mouse(.leftMouseUp, px, y); await nap(420) }
        await nap(300); snap("plain")
        check("+가 시간 줄 끝에 있음", abs(m.strip.maxX + JoinButton.room + 14 + SideRail.width - 960) < 1, "\(m.strip)")

        // 끌어 넣기
        let board = NSPasteboard.withUniqueName(), usual = MusicDrop.board; MusicDrop.board = board; defer { MusicDrop.board = usual; board.releaseGlobally() }
        board.clearContents(); board.writeObjects([b as NSURL])
        let info = FakeDrag(board, CGPoint(x: x(2.5), y: y))
        func target(_ v: NSView) -> NSView? { v.registeredDraggedTypes.isEmpty ? v.subviews.lazy.compactMap(target).first : v }
        let d = (target(host) ?? host) as NSDraggingDestination
        let op = d.draggingEntered?(info) ?? []; _ = d.draggingUpdated?(info); await nap(400); snap("drop")
        check("시간 줄로 끌어 오면 그 자리가 벌어짐", op == .copy && m.gate?.inside == true && abs((m.gate?.at ?? 0) - 2.5) < 0.05 && !m.changed, "\(String(describing: m.gate))")
        d.draggingExited?(info); await nap(60)
        check("벗어나면 닫힘", m.gate == nil && !m.changed, "")
        info.spot = CGPoint(x: x(2.5), y: 400); _ = d.draggingEntered?(info); _ = d.draggingUpdated?(info); await nap(60)
        check("영상 위로 오면 맨 뒤에", m.gate == .init(at: m.trim.end, index: 1), "\(String(describing: m.gate))")
        _ = d.prepareForDragOperation?(info); let took = d.performDragOperation?(info) ?? false; d.concludeDragOperation?(info)
        await wait(m); await nap(500)
        check("놓으면 이어 붙음", took && m.reel.clips.count == 2 && m.gate == nil && m.pickedClip == m.reel.clips[1].id, "\(m.reel.clips.count)")
        board.clearContents()
        m.join([c]); await wait(m)
        for _ in 0..<SelfTest.patient(100) where m.strips.count < 3 || m.strips.values.contains(where: { $0.count < 12 }) { await nap(30) }
        m.edit { m.stage.backdrop = 1; m.stage.padding = 0.08; m.stage.corner = 0.03 }; m.setZoom(true); m.edit { m.zooms = [] }; m.seek(4.5); m.insertZoom(); if let i = m.reel.clips.last?.id { m.pickClip(i) }; m.seek(7)
        m.side = .clip; await nap(700); snap("panel")
        m.side = nil; await nap(400)

        // 끌어 옮기기. 고르지 않은 조각을 끌면 예전처럼 재생선이 따라온다.
        m.pickedClip = nil; let was = m.reel.clips.map(\.id); await drag(x(1), x(3))
        check("고르지 않은 조각을 끌면 재생선이 따라옴", m.reel.clips.map(\.id) == was && abs(m.time - 3) < 0.06, "\(m.time)")
        await click(x(5)); check("누르면 조각을 고름", m.pickedClip == was[1], "")
        await click(x(4.6)); check("고른 조각을 다시 누르면 재생선만 옮김", m.pickedClip == was[1] && abs(m.time - 4.6) < 0.06 && m.reel.clips.map(\.id) == was, "\(m.time)")
        let zoom = m.zooms.first?.start ?? -1, steps = m.done.count
        await drag(x(5), x(1.2), hold: "lift")
        check("고른 조각을 끌면 차례가 바뀜", m.reel.clips.map(\.id) == [was[1], was[0], was[2]] && m.done.count == steps + 1 && m.pickedClip == was[1], "\(m.reel.clips.map(\.start))")
        check("줌도 함께 옮겨짐", abs((m.zooms.first?.start ?? 9) - 0) < 0.05 && abs(held + 4) < 0.05 && m.carry == nil, "\(zoom) → \(m.zooms.first?.start ?? -1), \(held)")
        snap("moved")
        await drag(x(1), x(1.4)); check("조금만 끌었다 놓으면 제자리", m.reel.clips.map(\.id) == [was[1], was[0], was[2]] && m.done.count == steps + 1, "")
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
        _ = m.arrow(e); check("⌥→로 한 자리 뒤로", m.reel.clips.map(\.id) == was, "")
        w.appearance = NSAppearance(named: .darkAqua); await nap(250); snap("dark")

        // 최근 녹화 팝업
        let found = await Recent.load(but: a)
        check("최근 녹화를 새로운 것부터 셋까지", found.count <= 3 && !found.contains { $0.url.real.path == a.real.path } && found.map(\.made) == found.map(\.made).sorted(by: >), "\(found.count)")
        let now = Date(); check("언제 것인지 알려 줌", [5, 300, 7300, 90_000, 400_000].map { Recent.ago(now.addingTimeInterval(-$0), now: now) } == ["방금 전", "5분 전", "2시간 전", "어제", "4일 전"] && Recent.length(12.2) == "12초" && Recent.length(75) == "1:15", "")
        let image = try await AVAssetImageGenerator(asset: AVURLAsset(url: b)).image(at: .zero).image, tall = try await AVAssetImageGenerator(asset: AVURLAsset(url: c)).image(at: .zero).image
        let menu = NSHostingView(rootView: JoinMenu(model: m, ready: [Recent(url: b, seconds: 12, made: Moment.date, image: image), Recent(url: c, seconds: 7, made: Moment.date.addingTimeInterval(-300), image: tall)]).background(Color(nsColor: .windowBackgroundColor)))
        menu.appearance = NSAppearance(named: .aqua); menu.frame.size = menu.fittingSize; menu.layoutSubtreeIfNeeded(); await nap(60); EditorTest.snapshot(menu, dir.appendingPathComponent("join-menu.png"))
        while m.canUndo { m.undo() }; m.keep(); MovieNote.flush()
    }

    private static func pack(_ a: URL, _ b: URL, _ work: URL, _ check: (String, Bool, String) -> Void, _ on: (String) -> Void) async throws {
        guard let m = await MovieModel.load(a) else { return }
        let plain = work.appendingPathComponent("plain.peeko"), full = work.appendingPathComponent("full.peeko")
        m.insertZoom(); MovieNote.flush(); try FilmPack.write(a, to: plain)
        m.join([b]); await wait(m); m.keep(); MovieNote.flush(); let sent = m.now; m.close()
        try FilmPack.write(a, to: full)
        func version(_ u: URL) throws -> Int { let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }; return try FilmPack.head(h, u).version }
        check("이어 붙인 영상이 있을 때만 새 형식", try version(plain) == 1 && version(full) == 2, "")
        on("other")
        let got = try FilmPack.open(full, into: work.appendingPathComponent("other/media")), back = await MovieModel.load(got)
        check("다른 Mac에서도 이어진 채로 열림", back?.now == sent && back.map { abs($0.duration - 6) < 0.05 } == true, "\(String(describing: back?.stock.all))"); back?.close()
    }
}
