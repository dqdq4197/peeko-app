import AVFoundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let music = Color(red: 0.13, green: 0.72, blue: 0.63), musicBlock = Color(red: 0.08, green: 0.5, blue: 0.435), musicTag = Color(red: 0.055, green: 0.4, blue: 0.345)
}

/// 영상에 얹은 음악. 때는 저장될 영상에서 잰다. 앞을 잘라도 음악은 영상의 처음에서 시작한다.
struct Tune: Codable, Equatable, Identifiable {
    /// 이보다 짧은 소리는 배경 음악이 아니라 효과음으로 본다.
    static let effect = 10.0, shortest = 0.5
    var id = UUID()
    /// 보관함에 넣은 이름과, 보여 줄 이름.
    var file: String, name: String
    var start = 0.0
    /// 끝나는 때. 없으면 갈 수 있는 데까지.
    var end: Double?
    var loops = true, level = 0.6, ducks = true

    /// 길이가 length인 영상에서 들리는 동안. seconds는 곡의 길이.
    func span(_ length: Double, _ seconds: Double) -> (from: Double, to: Double) {
        let a = min(max(0, start), max(0, length - min(Self.shortest, length)))
        let far = loops ? length : min(length, a + seconds)
        return (a, min(far, max(end ?? far, a + min(0.1, seconds))))
    }
    func checked() -> Tune? {
        guard MusicStore.valid(file), start.isFinite, start >= 0, level.isFinite, Loudness.range.contains(level), end.map({ $0.isFinite && $0 > start }) ?? true else { return nil }
        return self
    }
}

/// 음악이 놓인 자리와 때마다의 크기. 때는 이은 때로 잰다. 들리는 소리와 보이는 물결을 모두 이것으로 만든다.
struct Score: Equatable {
    struct Point: Equatable { var t: Double, v: Double }
    /// 말하는 동안의 크기(−12dB), 작아지고 돌아오는 데 걸리는 때, 끝에서 작아지는 때.
    static let hushed = 0.25, down = 0.3, up = 0.6, fade = 2.0
    var at: Double, length: Double, seconds: Double
    private(set) var points: [Point]
    var end: Double { at + length }

    /// speech는 겹치지 않고 서로 떨어진, 말하는 동안.
    init(at: Double, length: Double, seconds: Double, fades: Bool, speech: [Calm]) {
        self.at = at; self.length = length; self.seconds = seconds
        var duck = [Point(t: -1, v: 1)]
        for s in speech { duck += [Point(t: s.start - Self.down, v: 1), Point(t: s.start, v: Self.hushed), Point(t: s.end, v: Self.hushed), Point(t: s.end + Self.up, v: 1)] }
        duck.append(Point(t: .greatestFiniteMagnitude, v: 1))
        let end = at + length, tail = fades ? min(Self.fade, length / 3) : 0
        var times = [at, end] + duck.map(\.t).filter { $0 > at && $0 < end }
        // 곡선처럼 작아지도록 잘게 나눈다.
        if tail > 0 { times += (0..<10).map { end - tail + tail * Double($0) / 10 } }
        times.sort()
        points = []
        for t in times where points.last.map({ t - $0.t > 0.002 }) ?? true {
            let left = tail > 0 ? min(1, max(0, (end - t) / tail)) : 1
            points.append(Point(t: t, v: Self.value(duck, t) * left * left * (3 - 2 * left)))
        }
        if fades, let l = points.indices.last { points[l].v = 0 }
    }
    private static func value(_ p: [Point], _ t: Double) -> Double {
        var lo = 0, hi = p.count - 1
        guard hi > 0, t > p[0].t else { return p.first?.v ?? 1 }
        guard t < p[hi].t else { return p[hi].v }
        while hi - lo > 1 { let m = (lo + hi) / 2; if p[m].t <= t { lo = m } else { hi = m } }
        return p[lo].v + (p[hi].v - p[lo].v) * (t - p[lo].t) / max(1e-9, p[hi].t - p[lo].t)
    }
    func volume(_ t: Double) -> Double { t < at || t > end ? 0 : Self.value(points, t) }
    func apply(_ p: AVMutableAudioMixInputParameters, level: Double) {
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 48_000) }
        for (a, b) in zip(points, points.dropFirst()) where time(b.t) > time(a.t) {
            p.setVolumeRamp(fromStartVolume: Float(a.v * level), toEndVolume: Float(b.v * level), timeRange: CMTimeRange(start: time(a.t), end: time(b.t)))
        }
    }
}

/// 말소리가 들리는 칸(0.1초)을 말하는 동안으로 잇는다.
enum Speech {
    static func spans(_ ticks: [Double]) -> [Calm] {
        var out: [Calm] = []
        for t in ticks { if let l = out.last, t - l.end < 0.5 { out[out.count - 1].end = t + CalmMap.tick } else { out.append(Calm(start: t, end: t + CalmMap.tick)) } }
        // 마우스 소리처럼 짧게 튀는 것은 말이 아니다.
        return out.filter { $0.length >= 0.25 }
    }
    /// 이은 때로 옮긴다. 사이가 짧으면 음악이 출렁이지 않게 하나로 본다.
    static func joined(_ all: [Calm], _ reel: Reel) -> [Calm] {
        var out: [Calm] = [], k = 0
        for r in reel.runs where !r.isHold {
            while k < all.count, all[k].end <= r.start { k += 1 }
            var i = k
            while i < all.count, all[i].start < r.end {
                let a = reel.joined(max(r.start + 1e-6, all[i].start)), b = reel.joined(min(r.end, all[i].end))
                if let l = out.last, a - l.end < 1.2 { out[out.count - 1].end = max(l.end, b) } else { out.append(Calm(start: a, end: b)) }
                i += 1
            }
        }
        return out
    }
}

/// 넣은 음악의 사본. 원래 파일을 옮기거나 지워도 다시 열었을 때 그대로 들린다.
enum MusicStore {
    static var folder: URL = Library.folder.deletingLastPathComponent().appendingPathComponent("music", isDirectory: true)
    static func valid(_ name: String) -> Bool {
        let p = name.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 2 && p[0].count == 24 && p[0].allSatisfy { "0123456789abcdef".contains($0) } && (1...5).contains(p[1].count) && p[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
    static func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
    static func canAdd(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true }
    /// 같은 곡은 한 번만 둔다. keep이면 영상이 보관함 밖에 있어 쓰는지 알 수 없으므로 정리하지 않는다.
    static func add(_ from: URL, keep: Bool) throws -> String {
        let h = try FileHandle(forReadingFrom: from); defer { try? h.close() }
        var sum = SHA256()
        while let d = try autoreleasepool(invoking: { try h.read(upToCount: 1 << 20) }), !d.isEmpty { sum.update(data: d) }
        let name = sum.finalize().prefix(12).map { String(format: "%02x", $0) }.joined() + "." + from.pathExtension.lowercased(), fm = FileManager.default
        guard valid(name) else { throw CaptureError("쓸 수 없는 파일입니다.") }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // 같은 디스크에서는 복제라 자리를 더 쓰지 않는다. 다 옮긴 뒤에 이름을 붙인다.
        if !fm.fileExists(atPath: url(name).path) {
            let part = folder.appendingPathComponent(UUID().uuidString + ".part")
            do { try fm.copyItem(at: from, to: part); try fm.moveItem(at: part, to: url(name)) } catch { try? fm.removeItem(at: part); throw error }
        }
        touch(name)
        if keep { fm.createFile(atPath: folder.appendingPathComponent(name + ".keep").path, contents: nil) }
        return name
    }
    static func touch(_ name: String) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(name).path) }
    /// 보관함의 어느 영상에서도 쓰지 않는 곡을 지운다. 방금 뺀 것은 되돌릴 수 있게 하루가 지난 것만 본다.
    static func tidy(_ media: URL = Library.folder, now: Date = Date()) {
        let fm = FileManager.default
        guard let movies = try? fm.contentsOfDirectory(at: media, includingPropertiesForKeys: nil),
              let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let used = Set(movies.filter { $0.pathExtension == "mov" }.flatMap(MovieNote.songs)), kept = Set(all.map(\.lastPathComponent))
        for f in all where (valid(f.lastPathComponent) || f.pathExtension == "part") && !used.contains(f.lastPathComponent) && !kept.contains(f.lastPathComponent + ".keep") {
            guard let t = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(t) > 86_400 else { continue }
            try? fm.removeItem(at: f)
        }
    }
}

/// 읽어 둔 곡. 물결은 0.05초마다의 크기(0~1)다.
struct Song: @unchecked Sendable {
    static let tick = 0.05
    let asset: AVURLAsset, track: AVAssetTrack, seconds: Double, wave: [Float]
    /// 소리가 나는 동안의 평균 크기(dB).
    let loud: Double
    /// 말하는 동안(파일의 때). 입힌 목소리에만 쓴다.
    var talk: [Calm] = []

    /// 읽기 전에 길이만 어림한다. 큰 파일은 볼 것도 없이 길다.
    static func isShort(_ url: URL) -> Bool {
        if Chime.of(url) != nil { return true }
        guard let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, n < 6_000_000, let f = try? AVAudioFile(forReading: url), f.fileFormat.sampleRate > 0 else { return false }
        return Double(f.length) / f.fileFormat.sampleRate < Tune.effect
    }
    static func track(_ url: URL) async throws -> (AVURLAsset, AVAssetTrack) {
        // MP3는 길이를 어림하기도 해서 정확히 읽게 한다.
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        if (try? await a.load(.hasProtectedContent)) == true { throw CaptureError("복사 방지가 된 곡이라 넣을 수 없습니다.") }
        guard let t = try? await a.loadTracks(withMediaType: .audio).first, let r = try? await t.load(.timeRange), r.duration.seconds.isFinite, r.duration.seconds > 0.02 else { throw CaptureError("소리를 읽을 수 없는 파일입니다.") }
        return (a, t)
    }
    static func load(_ url: URL) async throws -> Song {
        let (a, t) = try await track(url), reader = try AVAssetReader(asset: a), rate = 8000, box = Int(Double(rate) * tick) * 2
        // 하나로 합치면 커지므로 두 채널로 읽어 고르게 잰다.
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                                                                    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard reader.canAdd(o) else { throw CaptureError("소리를 읽을 수 없는 파일입니다.") }
        reader.add(o); guard reader.startReading() else { throw CaptureError("소리를 읽을 수 없는 파일입니다.") }
        var power: [Double] = [], sum = 0.0, n = 0
        while let s = o.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let b = s.dataBuffer else { continue }
            var d = [Int16](repeating: 0, count: b.dataLength / 2)
            CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 2, destination: &d)
            for v in d { let x = Double(v) / 32768; sum += x * x; n += 1; if n == box { power.append(sum / Double(n)); sum = 0; n = 0 } }
        }
        guard reader.status == .completed else { throw CaptureError("소리를 읽을 수 없는 파일입니다.") }
        if n > 0 { power.append(sum / Double(n)) }
        let heard = power.filter { $0 > 1e-5 }, top = max(1e-4, power.sorted()[max(0, power.count * 98 / 100 - 1)].squareRoot())
        return Song(asset: a, track: t, seconds: t.timeRange.duration.seconds, wave: power.map { Float(min(1, $0.squareRoot() / top)) },
                    loud: heard.isEmpty ? -60 : 10 * log10(heard.reduce(0, +) / Double(heard.count)),
                    talk: power.indices.filter { 10 * log10(power[$0] + 1e-10) > max(-50, 20 * log10(top) - 28) }.map { Calm(start: Double($0) * tick, end: Double($0 + 1) * tick) }.merged(0.5).filter { $0.length >= 0.2 })
    }
    /// 처음 크기. 다른 소리가 있으면 크게 녹음된 곡일수록 낮춰, 어느 곡을 넣어도 비슷하게 뒤에 깔린다.
    func fit(over sound: Bool) -> Double { sound ? (min(1, max(0.1, pow(10, (-22 - loud) / 20))) * 20).rounded() / 20 : 1 }
}

extension Score: Sendable {}
extension Score.Point: Sendable {}

extension Reel {
    /// 이은 동영상에 음악을 깐다. 곡이 짧으면 이어서 되풀이한다. 빨리 감은 곳에서도 음악은 원래 빠르기로 흐른다.
    static func lay(_ track: AVAssetTrack, _ s: Score, into film: AVMutableComposition) throws {
        guard let c = film.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError("음악을 넣을 수 없습니다.") }
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }
        let whole = track.timeRange, end = time(s.end)
        var at = time(s.at)
        while at < end {
            let n = CMTimeMinimum(whole.duration, end - at)
            guard n.seconds > 0.001 else { break }
            try c.insertTimeRange(CMTimeRange(start: whole.start, duration: n), of: track, at: at)
            at = at + n
        }
    }
}

extension MovieModel {
    /// 지금은 한 곡만 넣는다.
    var tune: Tune? { get { tunes.first } set { tunes = newValue.map { [$0] } ?? [] } }
    var song: Song? { tune.flatMap { songs[$0.file] } }
    var score: Score? { tune.flatMap { t in songs[t.file].map { score(t, $0) } } }
    func score(_ t: Tune, _ s: Song) -> Score {
        let p = t.span(trim.length, s.seconds)
        return Score(at: trim.start + p.from, length: max(0, p.to - p.from), seconds: s.seconds, fades: t.loops, speech: t.ducks ? talking : [])
    }
    /// 보관함 밖의 영상이면 넣은 소리를 정리하지 않는다.
    var keeps: Bool { url.deletingLastPathComponent().standardizedFileURL != Library.folder.standardizedFileURL }
    static func title(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping }

    /// 끌어다 놓은 파일. 10초가 안 되면 효과음으로, 아니면 음악으로 넣는다.
    func addSound(_ url: URL, at u: Double? = nil) { if Song.isShort(url) { addEffect(url, at: u) } else { addMusic(url) } }
    /// 파일을 보관하고 넣는다. 이미 넣은 음악이 있으면 바꾼다.
    func addMusic(_ url: URL) {
        guard progress == nil else { return }
        guard MusicStore.canAdd(url) else { HUD.show("음악 파일만 넣을 수 있습니다"); incoming = nil; return }
        let name = Self.title(url), keep = keeps
        incoming = name
        adding?.cancel()
        adding = Task {
            do {
                let job = Task.detached { () -> (String, Song) in
                    let file = try MusicStore.add(url, keep: keep)
                    do { return (file, try await Song.load(MusicStore.url(file))) } catch { throw error }
                }
                let (file, s) = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled, !closed, progress == nil else { return }
                endEdit()
                songs[file] = s
                let t = Tune(file: file, name: name, level: s.fit(over: hasSound))
                edit { tune = t }
                incoming = nil; pickedTune = t.id
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            } catch { if !Task.isCancelled { incoming = nil; HUD.show((error as? CaptureError)?.localizedDescription ?? "음악을 넣을 수 없습니다") } }
        }
    }
    func removeMusic() { guard progress == nil, tune != nil else { return }; pickedTune = nil; edit { tune = nil } }
    func changeTune(_ run: (inout Tune) -> Void) {
        guard progress == nil, var t = tune else { return }
        run(&t)
        guard t != tune else { return }
        if before != nil { tune = t } else { edit { tune = t } }
    }
    func setMusicLevel(_ v: Double) { changeTune { $0.level = min(Loudness.range.upperBound, max(0, v)) } }

    enum Hold { case whole, start, end }
    /// 음악을 옮기거나 끝을 당긴다. a와 b는 잡았을 때의 시작과 끝.
    func dragMusic(_ part: Hold, _ from: Tune, a: Double, b: Double, by d: Double) {
        guard let s = songs[from.file] else { return }
        let whole = trim.length
        changeTune { t in
            t = from; t.start = a
            switch part {
            case .whole:
                // 끝을 정해 두지 않았으면 끝은 영상 끝에 붙어 있고 시작만 바뀐다.
                let room = from.end != nil || !from.loops ? whole - (b - a) : whole - Tune.shortest
                t.start = min(max(0, room), max(0, a + d))
                if from.end != nil { t.end = t.start + (b - a) }
            case .start:
                t.start = min(b - min(Tune.shortest, b - a), max(0, a + d))
                if !from.loops { t.end = b }
            case .end:
                let far = from.loops ? whole : min(whole, a + s.seconds), to = max(a + min(Tune.shortest, b - a), b + d)
                t.end = to >= far - 0.02 ? nil : to
            }
        }
    }
}
