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

/// 포인터 기록과, 포인터 없는 원본의 보관을 본다.
enum TrackTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        var t = PointerTrack(width: 400, height: 300)
        t.shapes = [.init(png: Data([1, 2]), width: 20, height: 24, hotX: 4, hotY: 3), .init(png: Data([3]), width: 9, height: 18, hotX: 4, hotY: 9)]
        for s in [(0.0, 0.1, 0.2, 0), (0.02, 0.2, 0.2, 0), (0.02, 0.2, 0.2, 0), (0.01, 0.9, 0.9, 0), (0.04, 0.4, 0.4, 1), (3, 0.8, 1.4, 0)] { t.add(.init(t: s.0, x: s.1, y: s.2, shape: s.3)) }
        t.presses.append(.init(t: 0.03, x: 0.3, y: 0.3)); t.lift(at: 0.2); t.lift(at: 0.9)
        check("포인터 기록: 되풀이와 거꾸로 간 때는 빼기", t.spots.count == 4 && t.presses.first?.end == 0.2, "\(t.spots.count)")
        let mid = t.spot(0.03), rest = t.spot(2.9), before = t.spot(-1), end = t.spot(99)
        check("포인터 기록: 움직임은 잇고 멈춤은 그대로", mid.map { abs($0.x - 0.3) < 1e-6 && abs($0.y - 0.3) < 1e-6 && $0.shape == 0 } == true && rest?.x == 0.4 && rest?.shape == 1 && before?.x == 0.1 && end?.x == 0.8, "\(String(describing: mid))")
        let e = PropertyListEncoder(), d = PropertyListDecoder(); e.outputFormat = .binary
        guard let data = try? e.encode(t), let back = try? d.decode(PointerTrack.self, from: data) else { check("포인터 기록: 저장과 읽기", false, ""); return }
        check("포인터 기록: 저장과 읽기", back.shapes == t.shapes && back.presses == t.presses && zip(back.spots, t.spots).allSatisfy { abs($0.t - $1.t) < 1e-5 && abs($0.x - $1.x) < 1e-6 && $0.shape == $1.shape } && back.spots.count == 4, "\(data.count)바이트")
        var bad = t; bad.shapes = []
        check("포인터 기록: 손상된 것은 쓰지 않기", (try? e.encode(bad)).flatMap { try? d.decode(PointerTrack.self, from: $0) } == nil && (try? d.decode(PointerTrack.self, from: data.prefix(60))) == nil, "")

        let fm = FileManager.default, work = dir.appendingPathComponent("raw", isDirectory: true), media = work.appendingPathComponent("media", isDirectory: true), was = RawStore.folder
        defer { RawStore.folder = was }
        try? fm.removeItem(at: work); try? fm.createDirectory(at: media, withIntermediateDirectories: true)
        RawStore.folder = work.appendingPathComponent("originals", isDirectory: true)
        do {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let movie = media.appendingPathComponent("a.mov"), raw = try RawStore.make(), lost = try RawStore.make()
            let main = try MovieWriter(url: movie, width: 320, height: 200, fps: 30, tracks: []), copy = try MovieWriter(url: raw.screen, width: 320, height: 200, fps: 30, tracks: [], copy: true)
            func at(_ i: Int) -> CMTime { CMTime(value: CMTimeValue(i), timescale: 30) }
            // 원본이 조금 늦게 시작하고 도중에 멈췄다 이어도 길이가 같아야 한다.
            for i in 0..<60 {
                if i == 30 { main.pause(at: at(30)); copy.pause(at: at(30)) }
                if i == 45 { main.resume(at: at(45)); copy.resume(at: at(45)) }
                main.appendVideo(made!, at: at(i))
                if i >= 6 { copy.appendVideo(made!, at: at(i), from: main.origin) }
                try await Task.sleep(for: .milliseconds(5))
            }
            try await main.finish(at: at(60)); try await copy.finish(at: at(60))
            let (a, b) = (try await AVURLAsset(url: movie).load(.duration).seconds, try await AVURLAsset(url: raw.screen).load(.duration).seconds)
            check("원본과 본 영상의 처음과 끝이 같음", abs(a - 1.5) < 0.02 && abs(a - b) < 0.001, "\(a), \(b)")
            check("이름표를 달기 전에는 원본이 없음", RawStore.find(movie) == nil, "")
            try RawStore.seal(raw, t, to: movie)
            let desk = work.appendingPathComponent("desk.mov"); try fm.copyItem(at: movie, to: desk)
            check("복사한 동영상도 원본을 찾음", RawStore.find(desk)?.folder.lastPathComponent == raw.folder.lastPathComponent && RawStore.find(movie).flatMap(RawStore.track)?.spots.count == 4, "")
            let evil = work.appendingPathComponent("evil.mov"); try Data([0]).write(to: evil)
            _ = Data("../../x".utf8).withUnsafeBytes { setxattr(evil.path, "io.github.dqdq4197.peeko.raw", $0.baseAddress, 7, 0, 0) }
            check("엉뚱한 이름표는 따르지 않음", RawStore.find(evil) == nil && RawStore.name(evil) == nil, "")
            let other = RawStore.folder.appendingPathComponent("남의 폴더", isDirectory: true); try fm.createDirectory(at: other, withIntermediateDirectories: true)
            RawStore.tidy(media)
            let fresh = fm.fileExists(atPath: lost.folder.path), later = Date().addingTimeInterval(200_000)
            RawStore.tidy(work.appendingPathComponent("없는 폴더"), now: later)
            let safe = fm.fileExists(atPath: lost.folder.path)
            RawStore.tidy(media, now: later)
            check("짝이 없는 원본만 하루 뒤 정리", fresh && safe && !fm.fileExists(atPath: lost.folder.path) && fm.fileExists(atPath: raw.screen.path) && fm.fileExists(atPath: other.path), "\(fresh) \(safe)")
        } catch { check("원본 보관", false, "\(error)") }
        check("넓은 화면에서는 원본의 장면 수를 줄임", Recorder.cleanRate(2400 * 1600) == 60 && Recorder.cleanRate(3420 * 2224) == 30, "")
    }
}
