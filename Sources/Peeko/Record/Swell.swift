import AVFoundation
import SwiftUI

/// 소리 한 줄의 크기. 0.01초마다 가장 큰 값을 적고, 두 칸씩 묶은 것을 겹겹이 둔다. 한 시간짜리를 한 줄에 펼쳐도 몇 칸만 보면 된다.
struct Swell: Sendable {
    static let tick = 0.01
    let steps: [[Float]]
    /// 이 줄에서 크다고 할 만한 크기. 한 번 튄 소리에 나머지가 납작해지지 않게 한다.
    let top: Float

    init(_ all: [Float]) {
        var s = [all]
        while let l = s.last, l.count > 1 { s.append(stride(from: 0, to: l.count, by: 2).map { max(l[$0], $0 + 1 < l.count ? l[$0 + 1] : 0) }) }
        steps = s
        let heard = all.filter { $0 > 0.003 }.sorted()
        top = heard.isEmpty ? 0 : heard[(heard.count - 1) * 98 / 100]
    }
    /// 그동안의 가장 큰 값. 한 칸보다 짧게 물으면 칸 사이를 이어, 늘려도 계단이 보이지 않는다.
    func peak(_ a: Double, _ b: Double) -> Float {
        guard let all = steps.first, !all.isEmpty else { return 0 }
        let wide = (b - a) / Self.tick
        if wide < 1 {
            let p = (a + b) / 2 / Self.tick - 0.5, i = Int(p.rounded(.down)), k = Float(p - Double(i))
            func at(_ i: Int) -> Float { all.indices.contains(i) ? all[i] : 0 }
            return at(i) * (1 - k) + at(i + 1) * k
        }
        // 물은 폭의 8분의 1보다 굵지 않은 칸으로 본다. 옆의 소리가 끌려오지 않는다.
        let n = min(steps.count - 1, max(0, Int(log2(wide / 8)))), size = Self.tick * Double(1 << n), one = steps[n]
        let from = max(0, Int((a / size).rounded(.down))), to = min(one.count - 1, Int((b / size - 1e-9).rounded(.down)))
        return from <= to ? one[from...to].max()! : 0
    }

    /// 물결과, 말소리를 찾을 크기(CalmMap.volumes와 같은 값)를 한 번에 읽는다.
    static func read(_ asset: AVAsset, _ track: AVAssetTrack) async -> (swell: Swell, volumes: [Double])? {
        let rate = 8000, box = Int(Double(rate) * tick), group = Int((CalmMap.tick / tick).rounded())
        guard let r = try? AVAssetReader(asset: asset), let range = try? await track.load(.timeRange) else { return nil }
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                                        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard r.canAdd(o) else { return nil }
        r.add(o); guard r.startReading() else { return nil }
        // 소리가 늦게 시작하면 그만큼 빈 칸을 둔다.
        let late = max(0, range.start.seconds)
        var peaks = [Float](repeating: 0, count: Int((late / tick).rounded())), volumes = [Double](repeating: -120, count: Int((late / CalmMap.tick).rounded()))
        var top = 0, n = 0, sum = 0.0, boxes = 0
        while let s = await o.next() {
            guard !Task.isCancelled else { r.cancelReading(); return nil }
            guard let b = s.dataBuffer else { continue }
            var d = [Int16](repeating: 0, count: b.dataLength / 2)
            CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 2, destination: &d)
            for v in d {
                let x = Double(v) / 32768; sum += x * x; top = max(top, abs(Int(v))); n += 1
                guard n == box else { continue }
                peaks.append(Float(top) / 32768); top = 0; n = 0; boxes += 1
                if boxes == group { volumes.append(10 * log10(max(1e-12, sum / Double(box * group)))); sum = 0; boxes = 0 }
            }
        }
        guard r.status == .completed else { return nil }
        if n > 0 { peaks.append(Float(top) / 32768) }
        return (Swell(peaks), volumes)
    }
}

/// 이어 붙인 영상 전체의 소리. 때는 원본의 때다.
struct Swells: Equatable {
    struct Part { var at: Double, start: Double, length: Double, lanes: [(channel: Int, swell: Swell)] }
    private(set) var parts: [Part] = []
    private var top: Float = 1, stamp = 0
    private static var count = 0
    static func == (a: Self, b: Self) -> Bool { a.stamp == b.stamp }

    init() {}
    /// 아주 작게 녹음한 것은 키워 보이되, 조용한 방의 잡음까지 키우지는 않는다.
    init(_ p: [Part]) { parts = p; top = max(0.05, p.flatMap(\.lanes).map(\.swell.top).max() ?? 0); Self.count += 1; stamp = Self.count }

    /// 크기 조절이 물결에 주는 높이. 녹음한 그대로일 때 위로 조금 남고, 두 배로 키우면 꽉 찬다.
    static func gain(_ level: Double) -> Double { level <= 1 ? 0.86 * max(0, level).squareRoot() : 0.86 + 0.14 * (min(2, level) - 1) }
    /// 그동안 들리는 크기(0~1).
    func height(_ a: Double, _ b: Double, _ levels: [Double]) -> Double {
        let mid = (a + b) / 2
        guard let p = parts.last(where: { $0.at <= mid + 1e-9 }), mid < p.at + p.length + 1e-6 else { return 0 }
        let sum = p.lanes.reduce(0.0) { s, l in
            guard levels.indices.contains(l.channel), levels[l.channel] > 0 else { return s }
            let v = Double(l.swell.peak(a - p.at + p.start, b - p.at + p.start) / top) * Self.gain(levels[l.channel]); return s + v * v
        }
        return min(1, sum.squareRoot())
    }
}

extension MovieModel {
    /// 필름에 소리 칸을 둘지. 소리가 없거나 모두 껐으면 그림만 보인다. 읽는 동안에도 자리는 있어 도중에 그림 크기가 바뀌지 않는다.
    var waves: Bool { hasSound && levels.contains { $0 > 0 } }
    /// 파일마다 읽은 소리를 이어 붙인 차례대로 놓는다.
    var mergedSwells: Swells {
        Swells(stock.all.enumerated().map { i, c in
            .init(at: stock.at[i], start: c.start, length: c.length, lanes: basis.maps[i].enumerated().compactMap { k, to in basis.pieces[i].swells[k].map { (to, $0) } })
        })
    }
}

/// 조각 하나의 소리 물결. 재생하는 동안 다시 그리지 않도록 바뀔 때만 그린다.
struct FilmWave: View, Equatable {
    static let height: CGFloat = 18
    let swells: Swells, levels: [Double], run: Clip, per: Double, skip: CGFloat
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: Self, b: Self) -> Bool { a.swells == b.swells && a.levels == b.levels && a.run == b.run && a.per == b.per && a.skip == b.skip }

    /// 점은 조각의 처음부터 세어 놓는다. 밀어도 물결이 떨리지 않는다. 아래의 3pt는 조각의 테두리가 덮는다.
    static func path(_ s: Swells, _ levels: [Double], _ run: Clip, per: Double, skip: CGFloat, in r: CGRect) -> Path {
        let step: CGFloat = 0.5, base = r.maxY - 3, tall = r.height - 5, long = step * CGFloat(per * run.rate)
        var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: base - 0.75))
        if !run.isHold {
            var k = (skip / step).rounded(.up)
            while k * step - skip <= r.width {
                let t = run.start + Double(k * long)
                if t > run.end + 1e-6 { break }
                p.addLine(to: CGPoint(x: r.minX + k * step - skip, y: base - max(0.75, CGFloat(s.height(t, t + Double(long), levels)) * tall))); k += 1
            }
        }
        p.addLine(to: CGPoint(x: r.maxX, y: base - 0.75)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
        return p
    }
    /// 그림과 갈라 보이게 바탕을 깔고 그린다. 어두운 화면에서는 물결을 밝게 한다.
    static func draw(_ g: GraphicsContext, _ path: Path, in r: CGRect, dark: Bool) {
        g.fill(Path(r), with: .color(dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : .white)); g.fill(Path(r), with: .color(.accentColor.opacity(dark ? 0.24 : 0.14)))
        g.fill(path, with: .color(.accentColor)); if dark { g.fill(path, with: .color(.white.opacity(0.38))) }
    }
    var body: some View {
        Canvas { g, size in
            let r = CGRect(origin: .zero, size: size)
            Self.draw(g, Self.path(swells, levels, run, per: per, skip: skip, in: r), in: r, dark: scheme == .dark)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
