@testable import PeekoCore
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
                try await writer.add(made!, at: CMTime(value: CMTimeValue(i), timescale: 30))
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
        // Mac마다 할 수 있는 압축이 다르다. 없는 것을 넣으면 앱이 꺼지므로 되는 것을 골라야 한다.
        func pick(_ can: @escaping ([String: Any]) -> Bool) -> String {
            guard let s = try? MovieWriter.fit(.copy, width: 640, height: 400, fps: 60, can) else { return "없음" }
            let how = s[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
            return "\((s[AVVideoCodecKey] as? AVVideoCodecType)?.rawValue ?? "?")\(how["PrioritizeEncodingSpeedOverQuality"] != nil ? " 빠르게" : "") \(how[AVVideoAverageBitRateKey] != nil)"
        }
        func quick(_ s: [String: Any]) -> Bool { (s[AVVideoCompressionPropertiesKey] as? [String: Any])?["PrioritizeEncodingSpeedOverQuality"] != nil }
        let picks = [pick { _ in true }, pick { !quick($0) }, pick { $0[AVVideoCodecKey] as? AVVideoCodecType == .h264 }, pick { _ in false }]
        check("Mac이 할 수 있는 압축을 고름", picks == ["hvc1 빠르게 true", "hvc1 true", "avc1 true", "없음"], "\(picks)")
        do {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let movie = media.appendingPathComponent("a.mov"), raw = try RawStore.make(), lost = try RawStore.make()
            let main = try MovieWriter(url: movie, width: 320, height: 200, fps: 30, tracks: []), copy = try MovieWriter(url: raw.screen, width: 320, height: 200, fps: 30, tracks: [], kind: .copy)
            func at(_ i: Int) -> CMTime { CMTime(value: CMTimeValue(i), timescale: 30) }
            // 원본이 조금 늦게 시작하고 도중에 멈췄다 이어도 길이가 같아야 한다.
            for i in 0..<60 {
                if i == 30 { main.pause(at: at(30)); copy.pause(at: at(30)) }
                if i == 45 { main.resume(at: at(45)); copy.resume(at: at(45)) }
                try await main.add(made!, at: at(i))
                if i >= 6 { try await copy.add(made!, at: at(i), from: main.origin) }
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
        let big = 3420 * 2224, w = Recorder.cleanWay(big, engine: true, free: RawSlim.room), no = Recorder.cleanWay(big, engine: false, free: .max), tight = Recorder.cleanWay(big, engine: true, free: RawSlim.room - 1), narrow = Recorder.cleanWay(2400 * 1600, engine: true, free: .max)
        check("넓은 화면은 크게 받고, 못 하면 장면 수를 줄임", w == (60, .wide) && no == (30, .copy) && tight == (30, .copy) && narrow == (60, .copy), "")
        await slim(work: work, check: check)
    }

    /// 크게 받은 원본을 줄여도 장면과 때가 같고, 편집하는 동안에는 큰 파일을 지우지 않는다.
    private static func slim(work: URL, check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default
        RawStore.folder = work.appendingPathComponent("wide", isDirectory: true)
        func film(_ r: RawStore.Raw) async throws {
            let m = try MovieWriter(url: r.wide, width: 640, height: 400, fps: 60, tracks: [], kind: .wide)
            for i in 0..<60 where i % 7 != 3 {   // 화면이 멈춘 때가 섞여 장면 사이가 고르지 않다
                var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
                CVPixelBufferLockBaseAddress(b!, [])
                memset(CVPixelBufferGetBaseAddressOfPlane(b!, 0)!, Int32(30 + i * 3), CVPixelBufferGetBytesPerRowOfPlane(b!, 0) * 400); memset(CVPixelBufferGetBaseAddressOfPlane(b!, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(b!, 1) * 200)
                CVPixelBufferUnlockBaseAddress(b!, [])
                try await m.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 60))
            }
            try await m.finish(at: CMTime(value: 62, timescale: 60))
        }
        /// 장면마다의 때와 밝기.
        func read(_ u: URL) async throws -> [(Double, Int)] {
            let a = AVURLAsset(url: u), r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            r.add(o); r.startReading(); var l: [(Double, Int)] = []
            while let s = o.copyNextSampleBuffer() { guard let b = s.imageBuffer else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly); l.append((s.presentationTimeStamp.seconds, Int(CVPixelBufferGetBaseAddressOfPlane(b, 0)!.load(fromByteOffset: 5000, as: UInt8.self)))); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
            return l
        }
        do {
            // 압축이 따라오지 못할 만큼 몰아넣는다. 녹화는 장면이 빠져도 마지막 화면으로 끝나야 하고, 기다려 넣으면 하나도 빠지지 않아야 한다.
            for wait in [false, true] {
                let u = work.appendingPathComponent("rush-\(wait).mov"), m = try MovieWriter(url: u, width: 1920, height: 1200, fps: 60, tracks: [], kind: .copy)
                for i in 0..<60 {
                    var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 1920, 1200, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
                    CVPixelBufferLockBaseAddress(b!, [])
                    memset(CVPixelBufferGetBaseAddressOfPlane(b!, 0)!, Int32(30 + i * 3), CVPixelBufferGetBytesPerRowOfPlane(b!, 0) * 1200); memset(CVPixelBufferGetBaseAddressOfPlane(b!, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(b!, 1) * 600)
                    CVPixelBufferUnlockBaseAddress(b!, [])
                    let t = CMTime(value: CMTimeValue(i), timescale: 60)
                    if wait { try await m.add(b!, at: t) } else { m.appendVideo(b!, at: t) }
                }
                try await m.finish(at: CMTime(value: 62, timescale: 60))
                let l = try await read(u), end = l.last?.1 ?? 0
                if wait { check("기다려 넣으면 장면이 하나도 빠지지 않음", l.count >= 60 && l.count <= 61 && abs(end - 207) <= 3, "\(l.count)장, 끝 \(end)") }
                else { check("압축이 밀려도 마지막 화면으로 끝남", abs(end - 207) <= 3, "\(l.count)장, 끝 \(end)") }
            }
        } catch { check("몰아넣기", false, "\(error)") }
        do {
            let r = try RawStore.make(); try await film(r)
            try PropertyListEncoder().encode(PointerTrack(width: 320, height: 200)).write(to: r.pointer)
            check("줄이기 전에는 큰 파일을 씀", r.screen == r.wide, "")
            var hold: RawHold? = RawHold(r)
            let was = try await read(r.wide), ok = await RawSlim.make(r), now = try await read(r.small)
            let same = was.count == now.count && zip(was, now).allSatisfy { abs($0.0 - $1.0) < 0.0005 && abs($0.1 - $1.1) <= 3 }
            check("줄여도 장면과 때가 같음", ok && was.count >= 51 && was.count <= 52 && same, "\(was.count)장, \(now.count)장, 줄임 \(ok), 같음 \(same)")
            check("편집하는 동안 큰 파일을 두고, 새로 여는 것은 작은 파일", fm.fileExists(atPath: r.wide.path) && r.screen == r.small, "")
            do { var h: RawHold? = RawHold(r); withExtendedLifetime(h) {}; h = nil }
            let kept = fm.fileExists(atPath: r.wide.path)
            withExtendedLifetime(hold) {}; hold = nil
            check("모두 닫아야 큰 파일을 지움", kept && !fm.fileExists(atPath: r.wide.path), "\(kept)")
        } catch { check("원본 줄이기", false, "\(error)") }
        do {
            // 줄이는 도중에 꺼진 것, 녹화가 끊긴 것
            let cut = try RawStore.make(); try await film(cut); try PropertyListEncoder().encode(PointerTrack(width: 320, height: 200)).write(to: cut.pointer)
            let lost = try RawStore.make(); try Data([1]).write(to: lost.wide)
            let part = cut.folder.appendingPathComponent("part-x.mov"); try Data([1]).write(to: part)
            RawSlim.resume(); let young = fm.fileExists(atPath: lost.folder.path) && fm.fileExists(atPath: part.path)
            // 뒤에서 천천히 하는 일이라 바쁜 Mac에서는 오래 걸린다. 끝나면 바로 넘어간다.
            for _ in 0..<SelfTest.patient(1200) where fm.fileExists(atPath: cut.wide.path) { try await Task.sleep(for: .milliseconds(50)) }
            check("다시 켜면 이어서 줄임", fm.fileExists(atPath: cut.small.path) && !fm.fileExists(atPath: cut.wide.path), "")
            RawSlim.resume(now: Date().addingTimeInterval(3600))
            check("끊긴 녹화의 큰 파일은 치우고 온전한 것은 둠", young && !fm.fileExists(atPath: lost.folder.path) && !fm.fileExists(atPath: part.path) && fm.fileExists(atPath: cut.small.path), "")
            let bad = try RawStore.make(); try Data([1, 2, 3]).write(to: bad.wide)
            let made = await RawSlim.make(bad)
            let left = try fm.contentsOfDirectory(atPath: bad.folder.path).count
            check("줄이지 못하면 큰 파일을 그대로 둠", !made && fm.fileExists(atPath: bad.wide.path) && left == 1, "")
        } catch { check("이어서 줄이기", false, "\(error)") }
    }
}
