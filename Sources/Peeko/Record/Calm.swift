import AVFoundation
import SwiftUI

/// 화면도 소리도 멈춘 곳. 때는 원본 동영상에서 잰다.
struct Calm: Equatable {
    var start: Double, end: Double
    var length: Double { end - start }
}

/// 멈춘 곳을 찾는다. 기기 안에서만 살펴보고, 결과는 제안으로만 쓴다.
struct CalmMap: Sendable {
    /// 화면이 그대로인 곳, 포인터가 움직이거나 누른 때, 소리마다 말이나 소리가 들리는 때(0.1초 칸).
    var pictures: [Calm] = [], moves: [Double] = [], voices: [[Double]] = []
    static let least = 2.0, margin = 0.4, tick = 0.1

    /// 소리를 끈 것은 듣지 않는다. 움직임의 앞뒤에는 숨을 조금 남긴다.
    func spans(heard: [Bool]) -> [Calm] {
        var busy = moves
        for (i, v) in voices.enumerated() where i < heard.count && heard[i] { busy += v }
        busy.sort()
        var out: [Calm] = [], k = 0
        for p in pictures {
            var from = p.start
            func close(_ to: Double) { let c = Calm(start: from + Self.margin, end: to - Self.margin); if c.length >= Self.least { out.append(c) } }
            while k < busy.count, busy[k] < p.start { k += 1 }
            var j = k
            while j < busy.count, busy[j] <= p.end { close(busy[j]); from = busy[j] + Self.tick; j += 1 }
            k = j; close(p.end)
        }
        return out
    }

    /// 기준 장면과 견주어 거의 같은 동안을 잇는다. 바로 앞 장면과만 견주면 천천히 글을 쓰는 동안이 멈춘 것으로 보인다.
    static func still(_ times: [Double], differs: (Int, Int) -> Bool) -> [Calm] {
        guard var a = times.indices.first else { return [] }
        var out: [Calm] = []
        for i in times.indices.dropFirst() where differs(a, i) {
            if i - 1 > a { out.append(Calm(start: times[a], end: times[i - 1])) }
            a = i
        }
        if times.count - 1 > a { out.append(Calm(start: times[a], end: times[times.count - 1])) }
        return out
    }
    /// 칸마다의 크기(dB)에서 소리가 들리는 칸. 잡음은 녹음마다 달라 가장 조용한 쪽을 바닥으로 본다.
    static func loud(_ db: [Double]) -> [Double] {
        guard !db.isEmpty else { return [] }
        let floor = db.sorted()[db.count / 10], line = min(-38, max(-55, floor + 10))
        return db.indices.filter { db[$0] > line }.map { Double($0) * tick }
    }

    static func scan(_ url: URL, screen: URL?, duration: Double, moves: [Double]) async -> CalmMap? {
        guard duration >= least + 1, duration <= 3600 else { return nil }
        var map = CalmMap(moves: moves)
        guard let p = await pictures(screen ?? url, duration: duration), !Task.isCancelled else { return nil }
        map.pictures = p.filter { $0.length >= least }
        guard !map.pictures.isEmpty else { return map }
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return nil }
        for t in tracks {
            // 소리를 읽지 못하면 말소리를 빨리 감을 수 있으니 제안하지 않는다.
            guard let v = await volumes(asset, t) else { return nil }
            map.voices.append(loud(v))
        }
        return Task.isCancelled ? nil : map
    }
    private static func pictures(_ url: URL, duration: Double) async -> [Calm]? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)), step = max(0.5, duration / 1800)
        g.maximumSize = CGSize(width: 480, height: 480)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        var times: [Double] = [], out: [Calm] = [], base: [UInt8] = [], from = 0.0, last = 0.0
        for t in stride(from: 0, to: duration, by: step) { times.append(t) }
        if let l = times.last, duration - l > 0.1 { times.append(duration - 0.05) }
        for await r in g.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            guard !Task.isCancelled else { return nil }
            let t = r.requestedTime.seconds
            // 읽지 못한 장면에서는 끊는다.
            guard let image = try? r.image, let now = gray(image) else { if last > from { out.append(Calm(start: from, end: last)) }; base = []; from = t; last = t; continue }
            if base.isEmpty { base = now; from = t } else if differs(base, now, width: image.width) { if last > from { out.append(Calm(start: from, end: last)) }; base = now; from = t }
            last = t
        }
        if last > from { out.append(Calm(start: from, end: last)) }
        return out
    }
    static func gray(_ i: CGImage) -> [UInt8]? {
        var d = [UInt8](repeating: 0, count: i.width * i.height)
        let ok = d.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return true
        }
        return ok ? d : nil
    }
    /// 깜빡이는 커서는 같은 장면으로 본다. 아주 작거나, 바뀐 곳이 세로로 가느다란 한 줄뿐일 때다. 글을 쓰면 옆으로 넓어진다.
    static func differs(_ a: [UInt8], _ b: [UInt8], width: Int) -> Bool {
        guard a.count == b.count, width > 0 else { return true }
        var n = 0, left = Int.max, right = -1
        a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
            for i in 0..<a.count where abs(Int(a[i]) - Int(b[i])) > 24 { n += 1; let x = i % width; if x < left { left = x }; if x > right { right = x } }
        } }
        return n > 8 && right - left >= 4
    }
    static func volumes(_ asset: AVAsset, _ track: AVAssetTrack) async -> [Double]? {
        guard let r = try? AVAssetReader(asset: asset), let range = try? await track.load(.timeRange) else { return nil }
        let rate = 8000, box = Int(Double(rate) * tick)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                                        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard r.canAdd(o) else { return nil }
        r.add(o); guard r.startReading() else { return nil }
        // 소리가 늦게 시작하면 그만큼 빈 칸을 둔다.
        var out = [Double](repeating: -120, count: max(0, Int((range.start.seconds / tick).rounded()))), sum = 0.0, n = 0
        while let s = o.copyNextSampleBuffer() {
            guard !Task.isCancelled else { r.cancelReading(); return nil }
            guard let b = s.dataBuffer else { continue }
            var d = [Int16](repeating: 0, count: b.dataLength / 2)
            CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 2, destination: &d)
            for v in d { let x = Double(v) / 32768; sum += x * x; n += 1; if n == box { out.append(10 * log10(max(1e-12, sum / Double(n)))); sum = 0; n = 0 } }
        }
        return r.status == .completed ? out : nil
    }
}

extension Reel {
    /// 아직 원래 빠르기인 조각 안의 멈춘 곳.
    func calm(_ all: [Calm]) -> [Calm] {
        clips.filter { $0.rate == 1 }.flatMap { c in all.map { Calm(start: max($0.start, c.start), end: min($0.end, c.end)) } }.filter { $0.length >= CalmMap.least }.sorted { $0.start < $1.start }
    }
    mutating func hurry(_ all: [Calm], _ rate: Double) {
        for s in calm(all) {
            split(s.start); split(s.end)
            // 조각 끝에 너무 가까워 나누지 못한 곳은 그 끝까지 함께 감는다.
            for c in clips where c.rate == 1 && c.start >= s.start - Clip.shortest && c.end <= s.end + Clip.shortest { setRate(c.id, rate) }
        }
    }
}

extension MovieModel {
    static let hurryRate = 4.0
    /// 지금 빨리 감을 수 있는 멈춘 곳.
    var idle: [Calm] { reel.calm(calm) }
    static func saved(_ c: [Calm]) -> Double { c.reduce(0) { $0 + $1.length } * (1 - 1 / hurryRate) }
    func hurry() {
        let c = idle
        guard progress == nil, !c.isEmpty else { return }
        stopPlaying(); pointsCalm = false
        edit { reel.hurry(c, Self.hurryRate) }
    }
}

/// 멈춘 곳을 찾았을 때만 나오는 제안. 가리키면 어디인지 시간 줄에 보여 준다.
struct CalmButton: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let c = model.idle, on = !c.isEmpty && model.pickedClip == nil && model.picked == nil && model.pickedTune == nil && model.pickedEffect == nil && model.progress == nil
        ZStack {
            if on {
                let gain = MovieModel.seconds(MovieModel.saved(c))
                Button { model.hurry(); NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "forward.fill").font(.system(size: 9.5)).foregroundStyle(Color.clip)
                        Text("멈춘 곳 빨리 감기").font(.system(size: 11.5, weight: .medium))
                        Text("−\(gain)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                    }.fixedSize().padding(.horizontal, 9).frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(BarButtonStyle(fill: 0.06, tint: .primary)).onHover { model.pointsCalm = $0 }.onDisappear { model.pointsCalm = false }
                .help("화면과 소리가 멈춘 \(c.count)곳을 \(ZoomLane.name(MovieModel.hurryRate))로 감아 \(gain) 줄입니다. ⌘Z로 되돌릴 수 있습니다")
                .accessibilityLabel("멈춘 \(c.count)곳 빨리 감기, \(gain) 줄어듦")
                .transition(.opacity.combined(with: .offset(y: still ? 0 : 4)))
            }
        }.animation(still ? nil : .snappy(duration: 0.24), value: on)
    }
}

/// 시간 줄 위에 비추는 멈춘 곳.
struct CalmMarks: View {
    @ObservedObject var model: MovieModel
    let x: (Double) -> CGFloat, height: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.pointsCalm {
                ForEach(Array(model.idle.enumerated()), id: \.offset) { _, c in
                    let a = x(c.start), w = max(4, x(c.end) - a)
                    RoundedRectangle(cornerRadius: 5).fill(Color.clip.opacity(0.42)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.clip, lineWidth: 2))
                        .overlay { if w > 26 { Image(systemName: "forward.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2) } }
                        .frame(width: w, height: height).offset(x: a)
                }.transition(.opacity)
            }
        }.animation(.easeOut(duration: 0.14), value: model.pointsCalm).allowsHitTesting(false).accessibilityHidden(true)
    }
}
