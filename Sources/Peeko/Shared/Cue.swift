import AVFoundation

/// 앱이 내는 짧은 소리. 캡처는 나무 스위치, 녹화는 칼림바다. 영상에 얹는 효과음(Chime)과는 따로다.
/// 녹화하는 영상에는 섞이지 않는다. 컴퓨터 소리에서는 macOS가 우리 앱의 소리를 빼 주고, 마이크에는 녹화가 멈춰 있는 동안에만 내서 들어가지 않는다.
enum Cue: String, CaseIterable, Identifiable {
    case tick, low, pop, snap
    case start, stop, pause, resume
    var id: String { rawValue }

    /// 캡처 소리로 고를 수 있는 것.
    static let shots: [Cue] = [.tick, .low, .pop, .snap]
    var name: String {
        switch self {
        case .tick: L("똑딱"); case .low: L("낮은 똑딱"); case .pop: L("뽁"); case .snap: L("찰칵")
        case .start: L("녹화 시작"); case .stop: L("녹화 끝"); case .pause: L("일시정지"); case .resume: L("계속 녹화")
        }
    }
    /// 내기 시작해서 마이크에 들리지 않을 만큼 잦아들 때까지(초). 소리가 스피커로 나오기까지 늦는 것도 넉넉히 넣었다.
    var quiet: Double {
        switch self { case .start: 0.68; case .stop: 0.75; case .pause, .resume: 0.36; default: 0.2 }
    }

    // MARK: 내기

    /// 점검에서는 소리를 내지 않고 무엇을 언제 냈는지만 남긴다.
    @MainActor static var silent = false
    @MainActor static var defaults = UserDefaults.standard
    @MainActor private(set) static var log: [(cue: Cue, at: Double)] = []
    @MainActor private static var turn = 0

    /// 캡처 소리로 '없음'을 골랐을 때 적어 두는 값.
    static let none = "none"
    /// 고른 캡처 소리. '없음'이면 nil.
    @MainActor static var shot: Cue? {
        let picked = defaults.string(forKey: Pref.captureCue)
        return picked == none ? nil : shots.first { $0.rawValue == picked } ?? .tick
    }

    /// 한 장 찍었을 때. 녹화하는 동안에는 마이크에 들어가므로 내지 않는다.
    @MainActor static func captured() { if Recorder.current == nil { shot?.play() } }
    /// 녹화가 바뀔 때. 다 잦아들 때까지 걸리는 때를 돌려준다. 꺼 두었으면 0.
    @MainActor @discardableResult static func recording(_ c: Cue) -> Double {
        guard defaults.object(forKey: Pref.recordSound) as? Bool ?? true else { return 0 }
        c.play(); return c.quiet
    }
    @MainActor func play() {
        Self.log = Self.log.suffix(31) + [(self, Moment.now)]; Self.turn += 1
        if !Self.silent { Speaker.shared.play(self, Self.turn % Self.takes) }
    }

    // MARK: 만들기

    /// 조금씩 다른 세 벌. 이어 찍어도 기계처럼 똑같이 되풀이되지 않는다.
    static let takes = 3
    func samples(_ take: Int = 0) -> [[Double]] {
        switch self {
        case .tick: Strike.switched(3, take)
        case .low: Strike.switched(5, take)
        case .pop: Strike.bubble(3, take)
        case .snap: Strike.shutter(take)
        // 시작과 끝은 짝이다. 레에서 라로 올라가고, 거꾸로 내려온다.
        case .start: Strike.kalimba([(0.003, 587.3, 0.28, 0.055), (0.105, 880, 0.33, 0.1)], 0.72, -28.5, take)
        case .stop: Strike.kalimba([(0.003, 880, 0.3, 0.05), (0.105, 587.3, 0.34, 0.12)], 0.78, -28.5, take)
        case .pause: Strike.kalimba([(0.003, 440, 0.3, 0.05)], 0.45, -32, take)
        case .resume: Strike.kalimba([(0.003, 880, 0.3, 0.055)], 0.45, -32, take)
        }
    }
    func wav(_ take: Int = 0) -> Data {
        let s = samples(take), n = s[0].count
        var d = Data(capacity: 44 + n * 4)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let rate = UInt32(Strike.rate)
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 4)); d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(2))
        put(rate); put(rate * 4); put(UInt16(4)); put(UInt16(16)); d.append(contentsOf: Array("data".utf8)); put(UInt32(n * 4))
        for i in 0..<n { for c in 0..<2 { put(Int16(max(-1, min(1, s[c][i])) * 32767)) } }
        return d
    }

    /// 소리는 처음 낼 때 만들어 둔다. 만드는 것도 내는 것도 화면을 그리는 줄 밖에서 한다.
    private final class Speaker: @unchecked Sendable {
        static let shared = Speaker()
        private let queue = DispatchQueue(label: "peeko.cue", qos: .userInteractive)
        private var made: [String: Data] = [:], playing: [AVAudioPlayer] = []
        func play(_ c: Cue, _ take: Int) {
            queue.async {
                let key = "\(c.rawValue)\(take)", data = self.made[key] ?? c.wav(take)
                self.made[key] = data
                guard let p = try? AVAudioPlayer(data: data) else { return }
                // 이어서 내도 앞의 소리를 끊지 않는다.
                self.playing = self.playing.filter(\.isPlaying) + [p]
                p.volume = 0.65; p.play()
            }
        }
    }
}

/// 물건이 부딪히는 소리. 짧게 닿은 힘이 여러 배음을 울리고, 작은 방에서 좌우로 되돌아온다. 같은 벌은 언제 만들어도 같다.
struct Strike {
    static let rate = 48_000.0
    typealias Ring = (f: Double, fall: Double, v: Double)
    private var out: [[Double]]
    private var seed: Int32
    private init(_ seconds: Double, _ take: Int) { out = Array(repeating: [Double](repeating: 0, count: Int(seconds * Self.rate)), count: 2); seed = Int32(1000 + take * 97) }

    // MARK: 소리들

    /// 잘 만든 스위치. 낮게 눌리고 높게 올라온다. down은 내린 반음 수.
    static func switched(_ down: Double, _ take: Int) -> [[Double]] {
        var s = Strike(0.34, take)
        let k = pow(2, -down / 12), l = 1 + down * 0.025, t = 0.003 + 0.055 * l
        func low(_ r: [Ring]) -> [Ring] { r.map { ($0.f * k, $0.fall * l, $0.v) } }
        s.body(0.003, s.hit(0.7 * l, 0.04), low([(523, 0.011, 1), (1390, 0.006, 0.4), (2870, 0.0035, 0.25), (5200, 0.002, 0.14)]), 0.44, 0.12)
        s.body(0.003, s.hit(2.2, 0), [(max(150, 210 * k), 0.011 * l, 1)], 0.2, 0.05)
        s.body(t, s.hit(0.5 * l, 0.04), low([(784, 0.012, 1), (2090, 0.006, 0.42), (4300, 0.0032, 0.28), (6900, 0.0018, 0.15)]), 0.46, 0.12)
        s.room(0.1, 0.1, 0.4, 0.003)
        return s.finish(-29, 13_000, 0.03)
    }
    /// 위로 톡 튀는 공기 방울과 짧은 마침표.
    static func bubble(_ down: Double, _ take: Int) -> [[Double]] {
        var s = Strike(0.32, take)
        let k = pow(2, -down / 12), l = 1 + down * 0.025, t = 0.003 + 0.059 * l
        s.glide(0.003, 0.09 * l, 300 * k, 880 * k, bend: 0.017 * l, 0.55, attack: 0.0012, fall: 0.019 * l, second: 0.1 + down * 0.006)
        s.body(0.003, s.hit(0.25, 0.1), [(3100 * k, 0.0022, 0.6), (5600 * k, 0.0015, 0.4)], 0.1, 0.2)
        s.glide(t, 0.06 * l, 900 * k, 1320 * k, bend: 0.01 * l, 0.2, attack: 0.001, fall: 0.012 * l, second: 0.08)
        s.body(t, s.hit(0.22, 0.1), [(4200 * k, 0.002, 0.6), (6800 * k, 0.0014, 0.3)], 0.06, 0.2)
        s.room(0.1, 0.1, 0.4, 0.003)
        return s.finish(-29.5, 13_000, 0.03)
    }
    /// 가볍게 열리고 단단히 닫히는 셔터.
    static func shutter(_ take: Int) -> [[Double]] {
        var s = Strike(0.3, take)
        s.body(0.003, s.hit(0.22, 0.2), [(2350, 0.0042, 0.8), (3720, 0.0034, 0.7), (5480, 0.0026, 0.5), (7900, 0.0018, 0.3), (1180, 0.005, 0.3)], 0.34, 0.3)
        s.body(0.072, s.hit(0.3, 0.15), [(1480, 0.0065, 0.8), (2210, 0.0052, 0.65), (3390, 0.0038, 0.5), (5150, 0.0026, 0.35), (7400, 0.0018, 0.2), (690, 0.009, 0.5)], 0.55, 0.3)
        s.body(0.072, s.hit(1.8, 0), [(236, 0.013, 1)], 0.38, 0.05)
        s.room(0.1, 0.12, 0.35, 0.003)
        return s.finish(-29, 14_000, 0.03)
    }
    /// 엄지로 튕기는 쇠 건반.
    static func kalimba(_ notes: [(at: Double, f: Double, v: Double, fall: Double)], _ seconds: Double, _ loud: Double, _ take: Int) -> [[Double]] {
        var s = Strike(seconds, take)
        for n in notes {
            s.body(n.at, s.hit(1.1, 0.08), [(n.f, n.fall, 1), (n.f * 2, n.fall * 0.32, 0.1), (n.f * 5.42, 0.012, 0.16), (n.f * 8.1, 0.006, 0.07)], n.v, 0.12)
            s.body(n.at, s.hit(0.8, 0.3), [(410, 0.008, 0.7), (1350, 0.004, 0.4)], n.v * 0.33, 0.3)
        }
        s.room(0.36, 0.2, 0.42, 0.007)
        return s.finish(loud, 11_000, 0.08)
    }

    // MARK: 재료

    private mutating func random() -> Double {
        seed = seed &+ 0x6D2B_79F5
        func down(_ v: Int32, _ n: UInt32) -> Int32 { Int32(bitPattern: UInt32(bitPattern: v) >> n) }
        var t = (seed ^ down(seed, 15)) &* (1 | seed)
        t = (t &+ (t ^ down(t, 7)) &* (61 | t)) ^ t
        return Double(UInt32(bitPattern: t ^ down(t, 14))) / 4_294_967_296
    }
    /// 닿는 순간의 힘. ms가 길수록 부드러운 물건이고, rough는 표면의 거친 결이다.
    private mutating func hit(_ ms: Double, _ rough: Double) -> [Double] {
        let n = Int((ms / 1000 * Self.rate).rounded())
        return (0..<n).map { i in let e = pow(sin(.pi * (Double(i) + 0.5) / Double(n)), 2); return e * (1 - rough) + e * (random() * 2 - 1) * rough }
    }
    /// 울리는 물체. 좌우의 높이와 때가 아주 조금 달라 넓게 들린다.
    private mutating func body(_ at: Double, _ push: [Double], _ rings: [Ring], _ v: Double, _ wide: Double) {
        let count = out[0].count
        for r in rings {
            let n = min(count, Int((r.fall * 8 * Self.rate).rounded()) + push.count)
            for c in 0..<2 {
                let f = r.f * (1 + (random() - 0.5) * min(0.004 * (1 + wide), 0.00012 / r.fall)), w = 2 * .pi * f / Self.rate, p = exp(-1 / (r.fall * Self.rate))
                let a = 2 * p * cos(w), b = -p * p, g = sin(w), k = Int(((at + (c == 1 ? 1 : -1) * (random() - 0.5) * 0.00025 * wide) * Self.rate + 0.5).rounded(.down))
                var y1 = 0.0, y2 = 0.0, top = 0.0, y = [Double](repeating: 0, count: n)
                for i in 0..<n { let x = (i < push.count ? push[i] * g : 0) + a * y1 + b * y2; y2 = y1; y1 = x; y[i] = x; top = max(top, abs(x)) }
                let s = v * r.v * (1 + (random() - 0.5) * 2 * wide) / max(top, 1e-12)
                for i in max(0, -k)..<max(max(0, -k), min(n, count - k)) { out[c][i + k] += y[i] * s }
            }
        }
    }
    /// 높이가 미끄러지는 음.
    private mutating func glide(_ at: Double, _ long: Double, _ from: Double, _ to: Double, bend: Double, _ v: Double, attack: Double, fall: Double, second: Double) {
        let n = Int((long * Self.rate).rounded()), k = Int((at * Self.rate).rounded())
        for c in 0..<2 {
            var p = 0.0
            for i in 0..<min(n, out[c].count - k) {
                let t = Double(i) / Self.rate
                p += 2 * .pi * (to + (from - to) * exp(-t / bend)) * (1 + (c == 1 ? 1 : -1) * 0.0006) / Self.rate
                let e = (1 - exp(-t / attack)) * exp(-t / fall) * min(1, Double(n - i) / (Self.rate * 0.01))
                out[c][i + k] += (sin(p) + second * sin(2 * p + 0.4) + second * 0.35 * sin(3 * p)) * e * v
            }
        }
    }
    /// 작은 방의 되울림. 처음 몇 번 되돌아온 뒤 높은 소리부터 사라진다.
    private mutating func room(_ long: Double, _ v: Double, _ damp: Double, _ late: Double) {
        let n = out[0].count, size = [523, 617, 743, 859, 977, 1103, 1259, 1409], pre = Int((late * Self.rate).rounded())
        let keep = size.map { pow(10, -3 * Double($0) / Self.rate / long) }
        let first = [0.0043, 0.0071, 0.0113, 0.0167, 0.0229].enumerated().map { (d: Int(($1 * Self.rate).rounded()), g: 0.5 * pow(0.72, Double($0)), c: $0 % 2) }
        var line = size.map { [Double](repeating: 0, count: $0) }, soft = [Double](repeating: 0, count: 8), s = soft, at = [Int](repeating: 0, count: 8)
        var wet = [[Double]](repeating: [Double](repeating: 0, count: n), count: 2)
        for i in 0..<n {
            let a = i >= pre ? out[0][i - pre] : 0, b = i >= pre ? out[1][i - pre] : 0
            var sum = 0.0
            for j in 0..<8 { soft[j] += (line[j][at[j]] - soft[j]) * (1 - damp); s[j] = soft[j] * keep[j]; sum += s[j] }
            for j in 0..<8 { line[j][at[j]] = (j % 2 == 1 ? b : a) * 0.5 + s[j] - sum / 4; at[j] = (at[j] + 1) % size[j] }
            wet[0][i] = s[0] - s[2] + s[4] - s[6]; wet[1][i] = s[1] - s[3] + s[5] - s[7]
            for e in first where i >= e.d { wet[e.c][i] += out[1 - e.c][i - e.d] * e.g; wet[1 - e.c][i] += out[e.c][i - e.d] * e.g * 0.45 }
        }
        for c in 0..<2 { let w = Self.pass(wet[c], .high, 260, 0.707); for i in 0..<n { out[c][i] += w[i] * v } }
    }
    private enum Pass { case low, high, shelf }
    private static func pass(_ x: [Double], _ kind: Pass, _ f: Double, _ q: Double) -> [Double] {
        let w = 2 * .pi * min(f, rate * 0.45) / rate, c = cos(w), a = sin(w) / 2 / q
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a0 = 1 + a, a1 = -2 * c, a2 = 1 - a
        switch kind {
        case .low: b1 = 1 - c; b0 = b1 / 2; b2 = b0
        case .high: b1 = -1 - c; b0 = (1 + c) / 2; b2 = b0
        case .shelf:
            // 귀가 예민한 높은 소리를 4dB 올려 크기를 잰다.
            let g = pow(10, 4.0 / 40), s = 2 * g.squareRoot() * a
            b0 = g * (g + 1 + (g - 1) * c + s); b1 = -2 * g * (g - 1 + (g + 1) * c); b2 = g * (g + 1 + (g - 1) * c - s)
            a0 = g + 1 - (g - 1) * c + s; a1 = 2 * (g - 1 - (g + 1) * c); a2 = g + 1 - (g - 1) * c - s
        }
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        return x.map { v in let y = (b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0; x2 = x1; x1 = v; y2 = y1; y1 = y; return y }
    }
    /// 가장 센 0.05초의 크기를 loud(dB)에 맞추고, 너무 낮거나 날카로운 소리를 덜고, 끝을 조용히 닫는다.
    private func finish(_ loud: Double, _ top: Double, _ close: Double) -> [[Double]] {
        let x = out.map { Self.pass(Self.pass($0, .high, 85, 0.707), .low, top, 0.6) }, n = x[0].count, box = Int(0.05 * Self.rate)
        let ear = x.map { Self.pass(Self.pass($0, .high, 300, 0.5), .shelf, 2500, 0.707) }
        var most = 0.0
        for a in stride(from: 0, through: n - box, by: 480) { var e = 0.0; for c in ear { for i in a..<(a + box) { e += c[i] * c[i] } }; most = max(most, e / Double(box) / 2) }
        let g = pow(10, (loud - 10 * log10(max(most, 1e-12))) / 20)
        return x.map { c in c.enumerated().map { tanh($1 * g * 1.3) / 1.3 * min(1, Double(n - $0) / (Self.rate * close)) } }
    }
}
