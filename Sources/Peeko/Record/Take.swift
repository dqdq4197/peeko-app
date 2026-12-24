import AVFoundation
import AppKit
import SwiftUI

/// 소리를 듣는 곳. 점검할 때는 마이크 대신 준비한 소리를 쓴다. 때는 컴퓨터의 시계로 잰다.
protocol Ear: AnyObject {
    func start(_ heard: @escaping @Sendable ([Float], Double) -> Void) async throws
    func stop()
}

final class MicEar: NSObject, Ear, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "peeko.voice"), id: String
    private var heard: (@Sendable ([Float], Double) -> Void)?
    init(_ id: String) { self.id = id }
    static func device(_ id: String) -> AVCaptureDevice? { (id.isEmpty ? nil : AVCaptureDevice(uniqueID: id)) ?? AVCaptureDevice.default(for: .audio) }
    func start(_ heard: @escaping @Sendable ([Float], Double) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError("마이크를 쓸 수 없습니다. 시스템 설정의 '개인정보 보호 및 보안 → 마이크'에서 Peeko를 켜 주세요.") }
        guard let d = Self.device(id), let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) else { throw CaptureError("마이크를 찾을 수 없습니다.") }
        let o = AVCaptureAudioDataOutput()
        o.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Polish.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        guard session.canAddOutput(o) else { throw CaptureError("마이크를 켤 수 없습니다.") }
        session.addInput(i); session.addOutput(o)
        self.heard = heard
        o.setSampleBufferDelegate(self, queue: queue)
        await withCheckedContinuation { c in queue.async { self.session.startRunning(); c.resume() } }
        guard session.isRunning else { throw CaptureError("마이크를 켤 수 없습니다.") }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput b: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let d = b.dataBuffer else { return }
        var s = [Float](repeating: 0, count: d.dataLength / 4)
        CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: s.count * 4, destination: &s)
        let host = CMClockGetHostTimeClock(), t = b.presentationTimeStamp
        heard?(s, session.synchronizationClock.map { CMSyncConvertTime(t, from: $0, to: host) }?.seconds ?? t.seconds)
    }
    func stop() { queue.async { self.session.stopRunning() } }
}

/// 들은 소리를 때에 맞춰 적는다. 시작하기로 한 때보다 앞선 소리는 크기만 본다.
final class TakeSink: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var file: AVAudioFile?, zero: Double?, written = 0, sum = 0.0, count = 0, ticks: [Float] = [], past: [Double] = [], spoke = -Double.infinity, loud: Float = 0, last = -Double.infinity
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-voice-\(UUID().uuidString).caf")
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Polish.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    func begin(at t: Double) { lock.withLock { zero = t } }
    func hear(_ s: [Float], _ at: Double) {
        lock.withLock {
            let box = Int(Polish.rate * Song.tick)
            last = at + Double(s.count) / Polish.rate
            for (i, v) in s.enumerated() {
                sum += Double(v) * Double(v); count += 1
                guard count == box else { continue }
                let p = sum / Double(count), d = Polish.db(p), t = at + Double(i) / Polish.rate
                sum = 0; count = 0; past.append(d); if past.count > 600 { past.removeFirst(200) }
                loud = Float(min(1, max(0, (d + 55) / 45)))
                // 방의 잡음보다 뚜렷이 커야 말로 본다. 쉬지 않고 말해도 말로 보도록 잡음의 크기에는 한도를 둔다.
                if d > max(-50, min(-45, past.sorted()[past.count / 10]) + 10) { spoke = t }
                if let zero, t >= zero { ticks.append(Float(p.squareRoot())) }
            }
            guard let zero, let file else { return }
            var from = Int(((at - zero) * Polish.rate).rounded()), s = s[...]
            // 조금씩 흔들리는 때는 무시하고 이어 적는다.
            if abs(from - written) < 480 { from = written }
            if from < written { s = s.dropFirst(written - from) } else if from > written { put([Float](repeating: 0, count: from - written)[...], file) }
            put(s, file)
        }
    }
    private func put(_ s: ArraySlice<Float>, _ file: AVAudioFile) {
        guard !s.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(s.count)) else { return }
        b.frameLength = AVAudioFrameCount(s.count)
        s.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
        if (try? file.write(from: b)) != nil { written += s.count }
    }
    /// 때마다의 크기, 지금 크기, 마지막으로 말한 때, 마지막으로 들은 때.
    var state: (ticks: [Float], loud: Float, spoke: Double, last: Double) { lock.withLock { (ticks, loud, spoke, last) } }
    func close() { lock.withLock { file = nil; zero = nil } }
    func drop() { close(); try? FileManager.default.removeItem(at: url) }
}

/// 녹음하는 동안의 모습.
struct Take: Equatable {
    enum Phase { case opening, counting, leading, rolling, ending }
    var phase = Phase.opening
    /// 시작할 때의 조각과, 시작한 자리(이은 때와 원본의 때).
    let base: Reel, from: Double, anchor: Double
    /// 남은 때와 전체. 앞을 들려줄 때도 함께 센다.
    var count = 3.0, whole = 3.0
    var length = 0.0, ticks: [Float] = [], loud: Float = 0
    /// 장면을 멈춰 둔 채 말하고 있는지, 영상이 끝나서 저절로 멈춘 것인지.
    var holding = false, tail = false
    var monitor = false
    var hot: Bool { phase == .rolling }
}

/// 영상과 마이크를 같은 시계로 맞추며 녹음한다.
@MainActor
final class Recital {
    /// 앞의 말을 들려주는 때, 말이 없으면 저절로 끝내는 때.
    static let lead = 2.0, quiet = 2.0
    private unowned let model: MovieModel
    private let ear: any Ear, sink: TakeSink, base: Reel, start: Double, end: Double, monitor: Bool
    private var timer: Timer?, run: Task<Void, Never>?, done = false
    /// 말하기 시작하는 때(컴퓨터의 시계)와, 영상을 마지막으로 틀기 시작한 때와 자리(이은 때).
    private var zero = 0.0, begun = 0.0, spot = 0.0, playing = false, lead = 0.0, muted = false
    /// 멈춰 둔 장면: 번호, 멈추기 전의 길이, 멈춘 때.
    private var hold: (id: UUID, had: Double, since: Double)?, passed = 0.0, drawn = 0.0

    init(_ model: MovieModel, from: Double, ear: any Ear, monitor: Bool) throws {
        self.model = model; self.ear = ear; self.monitor = monitor
        base = model.reel; start = from; end = model.trim.end; sink = try TakeSink()
        model.take = Take(base: base, from: from, anchor: base.source(from), monitor: monitor)
    }
    private static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    private func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }

    func open() {
        run = Task { [self] in
            do {
                let sink = sink
                try await ear.start { sink.hear($0, $1) }
                guard !done else { ear.stop(); return }
                // 바로 앞에 입힌 말이 있으면 그것을 듣고 이어 말한다. 없으면 셋을 센다.
                let near = model.spoken.contains { $0.at < start - 0.3 && $0.at + $0.length > start - Self.lead }
                lead = near ? min(Self.lead, start - model.trim.start) : 0
                if lead < 1 { lead = 0 }
                spot = start - lead
                let player = model.player
                player.currentItem?.forwardPlaybackEndTime = time(end)
                player.automaticallyWaitsToMinimizeStalling = false
                await player.seek(to: time(spot), toleranceBefore: .zero, toleranceAfter: .zero)
                for _ in 0..<150 where player.status != .readyToPlay || player.currentItem?.status != .readyToPlay { try? await Task.sleep(for: .milliseconds(20)) }
                guard !done else { return }
                guard player.status == .readyToPlay, player.currentItem?.status == .readyToPlay else { throw CaptureError("영상을 재생할 수 없습니다.") }
                _ = await player.preroll(atRate: 1)
                guard !done else { return }
                model.beginEdit()
                zero = Self.now + (lead > 0 ? 0.4 + lead : 3); begun = zero - lead
                sink.begin(at: zero)
                model.take?.phase = lead > 0 ? .leading : .counting
                model.take?.whole = lead > 0 ? lead : 3; model.take?.count = model.take!.whole
                timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
                RunLoop.main.add(timer!, forMode: .common)
            } catch { fail(error) }
        }
    }
    private func fail(_ e: Error) { guard !done else { return }; cancel(); HUD.show((e as? CaptureError)?.localizedDescription ?? "목소리를 녹음할 수 없습니다") }
    /// 영상이 지금 어디까지 갔는지.
    private var place: Double { min(end, max(spot, model.player.currentTime().seconds)) }

    private func tick() {
        guard !done, var t = model.take, t.phase != .ending else { return }
        let now = Self.now, s = sink.state, player = model.player
        if !playing, hold == nil, now > begun - 0.12 {
            if lead == 0, !monitor { quiet() }
            player.setRate(1, time: time(spot), atHostTime: time(max(begun, now + 0.02))); playing = true
        }
        if lead > 0, !muted, !monitor, now > zero - 0.04 { quiet() }
        t.loud = s.loud
        if now < zero { t.count = max(0.001, min(t.whole, zero - now)) } else {
            if t.phase != .rolling { t.phase = .rolling; model.hearTake(); NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
            t.length = now - zero; t.ticks = s.ticks
            if hold == nil, playing, now > begun + 0.2, player.rate == 0 { model.take = t; freeze(tail: true); return }
            // 마이크가 빠지면 거기까지만 쓴다.
            if s.last < now - 2, now - zero > 2 { HUD.show("마이크가 끊겨 녹음을 멈췄습니다"); finish(); return }
            if t.tail, let h = hold, now - max(h.since, s.spoke) > Self.quiet { model.take = t; finish(); return }
        }
        if t != model.take { model.take = t }
        if let h = hold {
            // 멈춘 장면이 말하는 만큼 길어진다. 시간 줄을 너무 자주 다시 그리지 않는다.
            if now - drawn > 0.08 { drawn = now; model.reel.setHold(h.id, h.had + now - h.since); if let c = model.reel.clips.first(where: { $0.id == h.id }) { model.show(c.end) } }
        } else if playing, now >= begun { model.show(max(passed, base.source(place))) }
    }
    private func quiet() { muted = true; model.player.isMuted = true }

    /// 장면을 멈추거나 다시 흘린다. 녹음은 그대로 이어진다.
    func toggle() {
        guard !done, model.take?.phase == .rolling else { return }
        if hold != nil { if model.take?.tail == false { resume() } } else { freeze(tail: false) }
    }
    private func freeze(tail: Bool) {
        model.player.pause()
        let p = tail ? end : place, since = max(zero, begun + p - spot), src = base.source(p, before: tail), had = model.reel.clips.first { $0.isHold && src >= $0.start - 1e-9 && src <= $0.end + 1e-9 }?.length ?? 0
        guard let id = model.reel.hold(at: src, 0.02) else { return }
        hold = (id, had, since); spot = p; playing = false; drawn = 0
        passed = model.reel.clips.first { $0.id == id }?.end ?? 0
        model.take?.holding = true; model.take?.tail = tail
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    private func resume() {
        guard let h = hold else { return }
        begun = Self.now + 0.06
        model.reel.setHold(h.id, h.had + begun - h.since)
        hold = nil; playing = true; model.take?.holding = false
        model.player.setRate(1, time: time(spot), atHostTime: time(begun))
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    func finish() {
        guard !done, let t = model.take, t.phase != .ending else { return }
        guard t.phase == .rolling else { cancel(); return }
        var stop = Self.now, next = 0.0
        let p = hold == nil ? min(place, start + stop - zero) : spot
        if let h = hold {
            if t.tail {
                // 말이 끝난 뒤의 빈 시간은 남기지 않는다.
                stop = max(h.since, min(stop, sink.state.spoke + 0.4))
                if stop - h.since < Clip.holds.lowerBound { stop = h.since; if h.had > 0 { model.reel.setHold(h.id, h.had) } else { model.reel.remove(h.id) } }
            }
            if stop > h.since { model.reel.setHold(h.id, h.had + stop - h.since) }
            next = passed
        } else { next = max(passed, base.source(p)) }
        let length = stop - zero
        guard length >= 0.3 else { cancel(); return }
        timer?.invalidate(); model.player.pause(); model.take?.phase = .ending; model.take?.length = length
        let ear = ear, sink = sink, keep = model.keeps, from = start, base = base, anchor = t.anchor
        run = Task { [self] in
            // 늦게 도착하는 소리까지 받는다.
            for _ in 0..<20 where sink.state.last < stop { try? await Task.sleep(for: .milliseconds(25)) }
            ear.stop(); sink.close()
            do {
                let made = try await Task.detached(priority: .userInitiated) { () -> (String, Song, String, Song) in
                    defer { try? FileManager.default.removeItem(at: sink.url) }
                    let n = Int(length * Polish.rate), all = try Polish.read(sink.url), raw = Array(all.prefix(n))
                    func put(_ s: [Float]) async throws -> (String, Song) {
                        let u = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-voice-\(UUID().uuidString).m4a")
                        defer { try? FileManager.default.removeItem(at: u) }
                        try Polish.write(s, u)
                        let f = try MusicStore.add(u, keep: keep)
                        return (f, try await Song.load(MusicStore.url(f)))
                    }
                    let a = try await put(raw), b = try await put(Polish.run(raw))
                    return (a.0, a.1, b.0, b.1)
                }.value
                guard !done else { return }
                done = true
                model.songs[made.0] = made.1; model.songs[made.2] = made.3
                let say = Say(file: made.0, clean: made.2, at: anchor, length: min(length, made.1.seconds, made.3.seconds))
                model.says = Say.clear(model.says, base, from: from, to: p, next: next) + [say]
                close()
                model.endEdit(); model.pickedSay = say.id
            } catch { fail(error) }
        }
    }
    /// 녹음하기 전으로 되돌린다.
    func cancel() {
        guard !done else { return }
        done = true; run?.cancel(); ear.stop(); sink.drop()
        model.reel = base; model.before = nil
        close()
        model.seek(base.source(start))
    }
    private func close() {
        timer?.invalidate(); timer = nil
        model.player.pause(); model.player.isMuted = false
        model.take = nil; model.recital = nil
        model.hearTake()
    }
}

extension MovieModel {
    /// 고른 마이크. 비어 있으면 Mac이 쓰는 마이크다.
    static let micKey = "voiceMicrophone", monitorKey = "voiceMonitor"
    var micID: String { get { Self.defaults?.string(forKey: Self.micKey) ?? Self.defaults?.string(forKey: Pref.microphoneID) ?? "" } set { objectWillChange.send(); Self.defaults?.set(newValue, forKey: Self.micKey) } }
    var monitors: Bool { get { Self.defaults?.bool(forKey: Self.monitorKey) ?? false } set { objectWillChange.send(); Self.defaults?.set(newValue, forKey: Self.monitorKey) } }

    /// 재생선부터 영상을 보며 목소리를 녹음한다.
    /// 녹음하는 동안에는 네 글쇠만 듣는다. 잘못 누른 다른 글쇠가 편집을 건드리지 않게 거른다.
    /// 메뉴와 단축키가 겹치면 SwiftUI가 어느 쪽에도 보내지 않는 일이 있어 창이 직접 받는다.
    func takeKey(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control]).isEmpty, ![36, 48, 76].contains(e.keyCode) else { return false }
        if e.isARepeat { return true }
        switch e.keyCode {
        case 49: recital?.finish()
        case 53: recital?.cancel()
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "h": recital?.toggle()
            case "v": recital?.finish()
            default: break
            }
        }
        return true
    }
    func record() {
        guard progress == nil, take == nil, scribing == nil else { return }
        finishWriting(); stopPlaying(); popup.close(); endEdit(); dropPick(); choosing = false
        if side != .sound { open(.sound) }
        refresh()
        // 끝까지 본 뒤에 누르면 처음부터 시작한다. 이미 입힌 목소리가 있으면 이어서 말할 수 있게 그 자리에 둔다.
        var u = min(trim.end, max(trim.start, reel.joined(time)))
        if says.isEmpty, u > trim.end - 0.05 { u = trim.start }
        do { recital = try Recital(self, from: u, ear: Self.ears?() ?? MicEar(micID), monitor: monitors); recital?.open() } catch { take = nil; HUD.show("목소리를 녹음할 수 없습니다") }
    }
    /// 점검할 때 마이크 대신 쓸 소리.
    static var ears: (() -> any Ear)?
    /// 재생하고 있는 자리(지금의 이은 때). 녹음하며 장면을 멈추면 재생하는 영상과 시간 줄의 때가 달라진다.
    var playhead: Double { let t = max(0, player.currentTime().seconds); return take.map { reel.joined(max(time, $0.base.source(t))) } ?? t }
    var playheadSource: Double { let t = max(0, player.currentTime().seconds); return take?.base.source(t) ?? reel.source(t) }
}
