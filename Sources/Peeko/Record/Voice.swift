import AVFoundation
import SwiftUI

extension Color { static let say = Color(red: 0.137, green: 0.53, blue: 0.72), take = Color(red: 0.86, green: 0.24, blue: 0.2) }

/// 영상을 보면서 입힌 목소리. 장면을 따라가도록 원본의 때에 매어 두고, 소리는 제 빠르기로 흐른다.
struct Say: Codable, Equatable, Identifiable {
    static let shortest = 0.1
    var id = UUID()
    /// 녹음한 그대로의 파일과, 잡음을 줄이고 크기를 고르게 한 파일.
    var file: String, clean: String? = nil
    var at: Double
    /// 파일에서 쓰는 부분.
    var skip = 0.0, length: Double
    func checked(_ duration: Double) -> Say? {
        guard MusicStore.valid(file), clean.map(MusicStore.valid) ?? true, [at, skip, length].allSatisfy(\.isFinite), at >= 0, at <= duration + 0.01, skip >= 0, length > 0.01, length < 86_400 else { return nil }
        return self
    }
    /// 앞의 d초를 버리고 원본의 때 t에 맨다.
    func later(_ d: Double, at t: Double) -> Say { var s = self; s.id = UUID(); s.skip += d; s.length -= d; s.at = t; return s }

    /// 다시 말한 뒤에 이만큼도 안 남은 예전 말의 끝은 말이 되지 않는 자투리라 버린다.
    static let scrap = 0.4
    /// 이은 때 a부터 b까지를 비운다. 뒤에 남는 부분은 원본의 때 next에 맨다.
    static func clear(_ all: [Say], _ reel: Reel, from a: Double, to b: Double, next: Double) -> [Say] {
        placed(all, reel).flatMap { p -> [Say] in
            let end = p.at + p.length
            guard p.at < b - 1e-6, end > a + 1e-6 || p.at >= a else { return [p.say] }
            var out: [Say] = []
            if a - p.at >= shortest { var l = p.say; l.length = a - p.at; out.append(l) }
            if end - b >= scrap { out.append(p.say.later(b - p.at, at: next)) }
            return out
        } + all.filter { reel.isCut($0.at) }
    }
    /// 장면을 지우거나 빨리 감기 전에 이음매에서 나눠 둔다. 뒤의 말이 제 장면을 지킨다.
    static func split(_ all: [Say], _ reel: Reel, at t: Double) -> [Say] {
        let u = reel.joined(t)
        return all.flatMap { s -> [Say] in
            guard !reel.isCut(s.at) else { return [s] }
            let d = u - reel.joined(s.at)
            guard d >= shortest, s.length - d >= shortest else { return [s] }
            var l = s; l.length = d
            return [l, s.later(d, at: t)]
        }
    }
    struct Spot: Equatable { var say: Say, at: Double, length: Double }
    /// 이은 때에서 들리는 자리. 지운 장면의 말은 빠지고, 다음 말이 시작되면 끝난다.
    static func placed(_ all: [Say], _ reel: Reel) -> [Spot] {
        var out = all.filter { !reel.isCut($0.at) }.map { Spot(say: $0, at: reel.joined($0.at), length: $0.length) }.sorted { $0.at < $1.at }
        for i in out.indices.dropLast() { out[i].length = min(out[i].length, out[i + 1].at - out[i].at) }
        return out.filter { $0.length > 0.02 }
    }
}

extension [Calm] {
    /// 사이가 짧으면 하나로 본다.
    func merged(_ near: Double) -> [Calm] {
        sorted { $0.start < $1.start }.reduce(into: []) { out, c in if let l = out.last, c.start - l.end < near { out[out.count - 1].end = Swift.max(l.end, c.end) } else { out.append(c) } }
    }
}

extension MovieModel {
    var spoken: [Say.Spot] { Say.placed(says, reel) }
    /// 들려줄 파일. 다듬기를 끄면 녹음한 그대로다.
    func voiceFile(_ s: Say) -> String { polished ? s.clean ?? s.file : s.file }
    var voiceShots: [Backing.Shot] {
        let t = trim
        return spoken.compactMap { p in
            let from = max(p.at, t.start), to = min(p.at + p.length, t.end), file = voiceFile(p.say)
            guard to - from > 0.02, let have = songs[file]?.seconds else { return nil }
            let skip = p.say.skip + from - p.at
            return have - skip > 0.02 ? .init(file: file, at: from, length: min(to - from, have - skip), skip: skip) : nil
        }
    }
    /// 말하는 동안(이은 때). 녹화할 때의 목소리와 입힌 목소리를 함께 본다.
    var talking: [Calm] {
        var out = voice.map { levels.indices.contains($0) && levels[$0] > 0 } == true ? Speech.joined(speech, reel) : []
        if sayLevel > 0 {
            for s in voiceShots { for c in songs[s.file]?.talk ?? [] where c.end > s.skip && c.start < s.skip + s.length { out.append(Calm(start: s.at + max(0, c.start - s.skip), end: s.at + min(s.length, c.end - s.skip))) } }
            out = out.merged(1.2)
        }
        return out
    }
    /// 말하는 동안 음악을 줄일 수 있는지.
    var canHush: Bool { voice != nil || !says.isEmpty }
    /// 입힌 목소리와 겹쳐 들리는, 녹화할 때의 목소리.
    var doubled: Int? { voice.flatMap { !says.isEmpty && !speech.isEmpty && levels.indices.contains($0) && levels[$0] > 0 ? $0 : nil } }
    /// 재생선이나 그 뒤에 목소리가 있는지.
    var retakes: Bool { let u = reel.joined(time); return spoken.contains { $0.at + $0.length > u + 0.05 } }

    /// 조각을 지우거나 빠르기를 바꾸기 전에 부른다.
    func pinSays(_ id: UUID) {
        guard let i = reel.clips.firstIndex(where: { $0.id == id }), !reel.clips[i].isHold else { return }
        // 이음매에서는 뒤 장면에 맨다.
        for c in reel.clips[i...].prefix(2) { says = Say.split(says, reel, at: min(c.end, c.start + 1e-6)) }
    }
    func setSayLevel(_ v: Double) {
        let v = min(Loudness.range.upperBound, max(0, v))
        guard progress == nil, v != sayLevel else { return }
        if before != nil { sayLevel = v } else { edit { sayLevel = v } }
    }
    func silenceSays() { setSayLevel(sayLevel == 0 ? loudSay : 0) }
    func setPolished(_ on: Bool) { guard progress == nil, on != polished else { return }; let was = playing; stopPlaying(); edit { polished = on }; if was { togglePlay() } }
    func removeSay(_ id: UUID) { guard progress == nil, says.contains(where: { $0.id == id }) else { return }; pickedSay = nil; edit { says.removeAll { $0.id == id } } }
    func removeSays() { guard progress == nil, !says.isEmpty else { return }; pickedSay = nil; edit { says = [] } }

    /// 옮기거나 끝을 당긴다. 이웃한 목소리와 겹치지 않는 데까지만 간다. from은 잡았을 때의 모습.
    func dragSay(_ from: Say.Spot, _ part: Hold, by d: Double) {
        guard let i = says.firstIndex(where: { $0.id == from.say.id }) else { return }
        let rest = spoken.filter { $0.say.id != from.say.id }, end = from.at + from.length
        let lo = rest.filter { $0.at < from.at }.map { $0.at + $0.length }.max() ?? 0, hi = rest.filter { $0.at > from.at }.map(\.at).min() ?? reel.total
        var s = from.say
        switch part {
        case .whole: s.at = reel.source(from.at + min(hi - end, max(lo - from.at, d)))
        case .start:
            let k = min(from.length - Say.shortest, max(max(-from.say.skip, lo - from.at), d))
            s.at = reel.source(from.at + k); s.skip += k; s.length = from.length - k
        case .end:
            let have = (songs[voiceFile(s)]?.seconds ?? 0) - s.skip
            s.length = max(Say.shortest, min(have, hi - from.at, from.length + d))
        }
        if says[i] != s { says[i] = s }
    }
}

/// 목소리 다듬기. 잡음을 줄인 다음 크기를 고르게 맞춘다.
enum Polish {
    static let rate = 48_000.0, target = -19.0
    static func read(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url)
        guard f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw CaptureError(L("녹음한 목소리를 읽을 수 없습니다.")) }
        try f.read(into: b)
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }
    /// 잃는 것 없이 줄여 둔다.
    static func write(_ s: [Float], _ url: URL) throws {
        let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16])
        for a in stride(from: 0, to: s.count, by: 1 << 16) {
            let n = min(1 << 16, s.count - a), b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            s.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + a, count: n) }
            try file.write(from: b)
        }
    }
    static func run(_ s: [Float]) -> [Float] { level((try? isolate(s)) ?? s) }

    /// macOS의 음성 분리로 잡음을 줄인다. 처리하면서 늦어진 만큼 당겨 화면과 맞춘다.
    static func isolate(_ s: [Float]) throws -> [Float] {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let what = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard s.count > 4800, AVAudioUnitComponentManager.shared().components(matching: what).first != nil else { return s }
        let unit = AVAudioUnitEffect(audioComponentDescription: what), room = Int(rate / 5), total = s.count + room
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.attach(player); engine.attach(unit)
        engine.connect(player, to: unit, format: format); engine.connect(unit, to: engine.mainMixerNode, format: format)
        let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total))!
        source.frameLength = AVAudioFrameCount(total)
        source.floatChannelData![0].update(repeating: 0, count: total)
        s.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
        try engine.start(); defer { engine.stop() }
        player.scheduleBuffer(source); player.play()
        var out: [Float] = []; out.reserveCapacity(total)
        let b = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        while out.count < total {
            guard try engine.renderOffline(AVAudioFrameCount(min(4096, total - out.count)), to: b) == .success, b.frameLength > 0 else { throw CaptureError(L("목소리를 다듬지 못했습니다.")) }
            out.append(contentsOf: UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        }
        let late = delay(s, out, most: room)
        return Array(out[late..<(late + s.count)])
    }
    /// 다듬은 소리가 몇 표본 늦었는지. 가장 크게 말한 1초를 맞대어 본다.
    static func delay(_ a: [Float], _ b: [Float], most: Int) -> Int {
        let n = min(a.count, Int(rate)), step = Int(rate / 10)
        var at = 0, best = -1.0
        for i in stride(from: 0, through: a.count - n, by: step) { var e = 0.0; for j in stride(from: i, to: i + n, by: 16) { e += Double(a[j] * a[j]) }; if e > best { best = e; at = i } }
        guard best > 1e-7 else { return 0 }
        func fit(_ k: Int, _ hop: Int) -> Double { var x = 0.0; for j in stride(from: at, to: at + n, by: hop) where j + k < b.count { x += Double(a[j] * b[j + k]) }; return x }
        // 거칠게 찾고 그 둘레만 촘촘히 본다.
        let near = stride(from: 0, to: most, by: 6).max { fit($0, 5) < fit($1, 5) } ?? 0
        return (max(0, near - 8)...min(most, near + 8)).max { fit($0, 2) < fit($1, 2) } ?? near
    }
    static func db(_ p: Double) -> Double { 10 * log10(p + 1e-10) }
    /// 작게 말한 곳은 키우고 크게 말한 곳은 낮춘다. 쉬는 곳은 키우지 않는다.
    static func level(_ s: [Float]) -> [Float] {
        let box = Int(rate / 20), n = (s.count + box - 1) / box
        guard n > 0 else { return s }
        let power = (0..<n).map { i -> Double in var e = 0.0; let a = i * box, b = min(s.count, a + box); for j in a..<b { e += Double(s[j]) * Double(s[j]) }; return e / Double(b - a) }
        let top = db(power.sorted()[n * 95 / 100]), floor = max(-52, top - 26), voiced = power.map { db($0) > floor }
        guard voiced.contains(true), top > -52 else { return s }
        func mean(_ r: Range<Int>) -> Double? { var e = 0.0, c = 0; for i in r where voiced[i] { e += power[i]; c += 1 }; return c > 0 ? db(e / Double(c)) : nil }
        let all = mean(0..<n)!, base = min(24, max(-14, target - all))
        // 1.5초쯤의 크기를 전체에 맞춘다. 말투의 세고 여림은 남긴다.
        var gain = (0..<n).map { i -> Double? in guard voiced[i], let m = mean(max(0, i - 15)..<min(n, i + 16)) else { return nil }; return base + min(8, max(-8, 0.65 * (all - m))) }
        var last = gain.compactMap { $0 }.first!
        for i in 0..<n { if let g = gain[i] { last = g } else { gain[i] = last } }
        let flat = (0..<n).map { i -> Double in let r = max(0, i - 4)..<min(n, i + 5); return pow(10, r.reduce(0) { $0 + gain[$1]! } / Double(r.count) / 20) }
        return s.indices.map { j in
            let x = Double(j) / Double(box) - 0.5, i = max(0, min(n - 1, Int(x.rounded(.down)))), k = min(1, max(0, x - Double(i))), g = flat[i] + (flat[min(n - 1, i + 1)] - flat[i]) * k
            let v = Double(s[j]) * g, m = abs(v)
            // 튀는 소리는 부드럽게 눌러 찌그러지지 않게 한다.
            return Float(m <= 0.6 ? v : (v < 0 ? -1 : 1) * (0.6 + 0.32 * tanh((m - 0.6) / 0.32)))
        }
    }
}
