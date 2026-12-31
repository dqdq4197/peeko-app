import AVFoundation

/// Peeko에 든 효과음. 음원 파일을 싣지 않고 처음 쓸 때 계산해서 만든다.
enum Chime: String, CaseIterable, Identifiable {
    case click, double, tap, key, shutter, toggle
    case ding, chime, notify, bell, done, error
    case whoosh, swoosh, slide, pop, boing, bounce
    case boom, thud, tada, sparkle, riser, drum
    var id: String { rawValue }

    static let groups: [(name: String, all: [Chime])] = [
        (L("누름"), [.click, .double, .tap, .key, .shutter, .toggle]), (L("알림"), [.ding, .chime, .notify, .bell, .done, .error]),
        (L("움직임"), [.whoosh, .swoosh, .slide, .pop, .boing, .bounce]), (L("강조"), [.boom, .thud, .tada, .sparkle, .riser, .drum]),
    ]
    var name: String {
        switch self {
        case .click: L("딸깍"); case .double: L("따닥"); case .tap: L("톡"); case .key: L("키보드"); case .shutter: L("찰칵"); case .toggle: L("스위치")
        case .ding: L("딩동"); case .chime: L("띠링"); case .notify: L("퐁"); case .bell: L("종"); case .done: L("완료"); case .error: L("오류")
        case .whoosh: L("휙"); case .swoosh: L("슝"); case .slide: L("스르륵"); case .pop: L("뿅"); case .boing: L("띠용"); case .bounce: L("통통")
        case .boom: L("두둥"); case .thud: L("쿵"); case .tada: L("짠"); case .sparkle: L("반짝"); case .riser: L("고조"); case .drum: L("두구두구")
        }
    }

    // MARK: 파일

    /// 소리를 고치면 숫자를 올려 새로 만든다.
    static var folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("io.github.dqdq4197.peeko/chimes-1", isDirectory: true)
    static let mark = "peeko-"
    /// 영상에 적어 두는 이름.
    var file: String { Self.mark + rawValue }
    static func of(_ file: String) -> Chime? { file.hasPrefix(mark) ? Chime(rawValue: String(file.dropFirst(mark.count))) : nil }
    static func of(_ url: URL) -> Chime? { url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path ? of(mark + url.deletingPathExtension().lastPathComponent) : nil }
    /// 만들어 둔 파일. 시스템이 지웠으면 다시 만든다.
    func url() throws -> URL {
        let to = Self.folder.appendingPathComponent(rawValue + ".wav"), fm = FileManager.default
        if fm.fileExists(atPath: to.path) { return to }
        try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let part = Self.folder.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? fm.removeItem(at: part) }
        try write(part)
        do { try fm.moveItem(at: part, to: to) } catch { if !fm.fileExists(atPath: to.path) { throw error } }
        return to
    }
    private func write(_ url: URL) throws {
        let s = samples(), f = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 1)!
        guard let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(s.count)), let c = b.floatChannelData else { throw CaptureError(L("효과음을 만들 수 없습니다.")) }
        b.frameLength = AVAudioFrameCount(s.count)
        for i in s.indices { c[0][i] = s[i] }
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Synth.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]).write(from: b)
    }

    // MARK: 소리

    func samples() -> [Float] {
        var s: Synth
        switch self {
        case .click:
            // 눌렀다 떼는 두 번의 소리. 떼는 쪽이 높고 작다.
            s = Synth(0.2)
            s.tick(0.002, body: 1900, snap: 1, 0.9); s.tick(0.085, body: 2700, snap: 0.8, 0.5)
        case .double:
            s = Synth(0.36)
            for t in [0.002, 0.15] { s.tick(t, body: 1900, snap: 1, 0.9); s.tick(t + 0.06, body: 2700, snap: 0.8, 0.45) }
        case .tap:
            s = Synth(0.22)
            s.tone(0.002, 0.2, from: 620, to: 330, 0.9, fall: 0.032); s.noise(0.002, 0.03, from: 2600, to: 1600, 0.25, width: 1.2) { exp(-$0 * 9) }
        case .key:
            s = Synth(0.95)
            for (t, v, f) in [(0.0, 0.9, 205.0), (0.13, 0.7, 240), (0.235, 0.8, 190), (0.41, 0.65, 255), (0.5, 0.75, 215), (0.68, 1, 165)] {
                s.tone(t + 0.003, 0.09, from: f * 1.2, to: f, 0.55 * v, fall: 0.018); s.tick(t + 0.002, body: 3100 + f * 3, snap: 1.1, 0.42 * v); s.tick(t + 0.062, body: 4200, snap: 0.8, 0.13 * v)
            }
        case .shutter:
            s = Synth(0.32)
            for (t, v, f) in [(0.002, 0.8, 2400.0), (0.018, 0.5, 3600), (0.112, 1, 1700), (0.128, 0.6, 2900)] { s.noise(t, 0.07, from: f * 1.3, to: f, v, width: 0.9) { exp(-$0 * 7) }; s.tick(t, body: f * 0.6, snap: 0.6, 0.35 * v) }
        case .toggle:
            s = Synth(0.24)
            s.tone(0.002, 0.12, from: 420, to: 260, 0.6, fall: 0.02); s.tick(0.002, body: 1500, snap: 0.9, 0.6); s.tone(0.07, 0.12, from: 760, to: 560, 0.45, fall: 0.02); s.tick(0.07, body: 2200, snap: 0.8, 0.45)
        case .ding:
            s = Synth(1.6)
            s.bell(0.002, 1318.5, 0.8, fall: 0.42); s.bell(0.36, 1046.5, 0.8, fall: 0.5)
        case .chime:
            s = Synth(1.2)
            for (i, f) in [1046.5, 1318.5, 1568, 2093].enumerated() { s.bell(0.002 + Double(i) * 0.075, f, 0.5 + Double(i) * 0.06, fall: 0.2 + Double(i) * 0.05) }
        case .notify:
            s = Synth(0.8)
            s.wood(0.002, 880, 0.8, fall: 0.13); s.wood(0.115, 1318.5, 0.7, fall: 0.18)
        case .bell:
            s = Synth(1.95)
            s.bell(0.002, 659.26, 0.8, fall: 0.6); s.bell(0.002, 661.5, 0.35, fall: 0.5)
        case .done:
            s = Synth(1.3)
            s.wood(0.002, 783.99, 0.6, fall: 0.16); s.bell(0.13, 1046.5, 0.55, fall: 0.36); s.bell(0.13, 1318.5, 0.35, fall: 0.32); s.wood(0.13, 523.25, 0.4, fall: 0.22)
        case .error:
            s = Synth(0.55)
            for (t, f) in [(0.002, 233.08), (0.2, 174.61)] { for k in 1...7 where k % 2 == 1 { s.tone(t, 0.17 + (t > 0.1 ? 0.12 : 0), from: f * Double(k), to: f * Double(k), 0.6 / pow(Double(k), 1.35), fall: 9, attack: 0.006, release: 0.04) } }
        case .whoosh:
            s = Synth(0.42)
            s.noise(0, 0.4, from: 500, to: 2800, 1, width: 0.75) { pow(sin(.pi * pow($0, 0.8)), 2) }; s.noise(0, 0.36, from: 260, to: 900, 0.6, width: 0.8) { pow(sin(.pi * $0), 2) }
        case .swoosh:
            s = Synth(0.85)
            s.noise(0, 0.8, from: 240, to: 5200, 1, width: 0.6) { pow($0, 1.8) * pow(max(0, 1 - pow($0, 9)), 1.3) }; s.tone(0.05, 0.72, from: 170, to: 620, 0.16, fall: 9, attack: 0.4, release: 0.16, bend: 0.7)
        case .slide:
            s = Synth(0.65)
            s.noise(0, 0.62, from: 1800, to: 3400, 1, width: 0.9) { pow(sin(.pi * $0), 1.4) * (0.6 + 0.4 * pow(abs(sin($0 * 62)), 0.7)) }
        case .pop:
            s = Synth(0.24)
            s.tone(0.002, 0.2, from: 340, to: 1500, 0.9, fall: 0.055, bend: 0.075); s.noise(0.002, 0.012, from: 2200, to: 1800, 0.2, width: 1) { 1 - $0 }
        case .boing:
            s = Synth(1.05)
            s.spring(0.002, 1, 0.8)
        case .bounce:
            s = Synth(1.05)
            for (t, v) in [(0.002, 1.0), (0.3, 0.72), (0.5, 0.52), (0.635, 0.37), (0.725, 0.26), (0.785, 0.17)] { s.tone(t, 0.16, from: 300, to: 410, v * 0.8, fall: 0.04, bend: 0.05); s.wood(t, 620, v * 0.22, fall: 0.03) }
        case .thud:
            s = Synth(0.75)
            s.tone(0.002, 0.7, from: 170, to: 48, 1, fall: 0.17, bend: 0.09); s.tone(0.002, 0.3, from: 340, to: 96, 0.4, fall: 0.07, bend: 0.09); s.noise(0.002, 0.2, from: 1100, to: 180, 0.6, width: 1.1) { exp(-$0 * 9) }
        case .boom:
            s = Synth(1.9)
            for (t, v) in [(0.002, 0.7), (0.3, 1.0)] { s.tone(t, 1.5, from: 150, to: 52, v, fall: t > 0.1 ? 0.42 : 0.16, bend: 0.12); s.tone(t, 0.7, from: 300, to: 104, 0.35 * v, fall: 0.13, bend: 0.1); s.noise(t, 0.35, from: 900, to: 160, 0.5 * v, width: 1.1) { exp(-$0 * 8) } }
        case .tada:
            s = Synth(1.7)
            for (t, d, v) in [(0.002, 0.11, 0.65), (0.17, 1.35, 1.0)] { for f in [392.0, 523.25, 659.26, 783.99, 1046.5] { s.brass(t, d, f, 0.2 * v) } }
            for (i, f) in [2093.0, 2637, 3136].enumerated() { s.bell(0.2 + Double(i) * 0.06, f, 0.13, fall: 0.4) }
        case .sparkle:
            s = Synth(1.5)
            for (i, f) in [2093.0, 3136, 2637, 4186, 3520, 2793.8, 4698.6, 3951, 5274, 4186].enumerated() { s.bell(0.002 + Double(i) * 0.062 + Double(i % 3) * 0.012, f, 0.5 - Double(i) * 0.025, fall: 0.11 + Double(i) * 0.022) }
        case .riser:
            s = Synth(1.75)
            s.noise(0, 1.6, from: 250, to: 7000, 0.9, width: 0.55) { pow($0, 2.2) * min(1, (1 - $0) * 24) }
            for k in [1.0, 1.5, 2.01] { s.tone(0, 1.6, from: 130 * k, to: 540 * k, 0.17, fall: 9, attack: 1.5, release: 0.05, bend: 1.6) }
            s.bell(1.6, 1080, 0.1, fall: 0.05)
        case .drum:
            s = Synth(2.0)
            var t = 0.0, i = 0
            while t < 1.36 { let v = 0.22 + 0.5 * pow(t / 1.36, 1.6); s.snare(t, i % 2 == 0 ? v : v * 0.82); t += 0.047; i += 1 }
            s.snare(1.42, 1.1); s.tone(1.42, 0.5, from: 130, to: 55, 1, fall: 0.12, bend: 0.06); s.noise(1.42, 0.56, from: 7000, to: 5200, 0.35, width: 1.3) { exp(-$0 * 5) }
        }
        return s.finish()
    }
}

/// 간단한 소리 만들기. 같은 소리는 언제 만들어도 같다.
struct Synth {
    static let rate = 44_100.0
    private(set) var s: [Double]
    private var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    init(_ seconds: Double) { s = [Double](repeating: 0, count: Int(seconds * Self.rate)) }

    private mutating func white() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(Int64(bitPattern: seed)) / Double(Int64.max) }
    private mutating func add(_ at: Double, _ dur: Double, _ run: (Double) -> Double) {
        let a = Int(at * Self.rate), n = min(s.count - a, Int(dur * Self.rate))
        for i in 0..<max(0, n) { s[a + i] += run(Double(i) / Self.rate) }
    }
    /// 높이가 미끄러지는 한 음. fall은 1/e로 줄어드는 때, bend는 높이가 다 바뀌는 때.
    mutating func tone(_ at: Double, _ dur: Double, from: Double, to: Double, _ v: Double, fall: Double, attack: Double = 0.0015, release: Double = 0.012, bend: Double? = nil) {
        var p = 0.0
        let bend = bend ?? dur * 0.5
        add(at, dur) { t in
            p += 2 * .pi * from * pow(to / from, min(1, t / bend)) / Self.rate
            return sin(p) * v * exp(-t / fall) * min(1, t / attack) * min(1, max(0, (dur - t) / release))
        }
    }
    /// 마른 '딱' 소리.
    mutating func tick(_ at: Double, body f: Double, snap: Double, _ v: Double) {
        tone(at, 0.05, from: f * 1.1, to: f, v * 0.7, fall: 0.0055, attack: 0.0003); tone(at, 0.04, from: f * 2.37, to: f * 2.3, v * 0.4, fall: 0.003, attack: 0.0003)
        noise(at, 0.012, from: 5200, to: 4200, v * snap * 0.8, width: 1.2) { exp(-$0 * 5) }
    }
    /// 맑은 종. 높은 배음일수록 빨리 사라진다.
    mutating func bell(_ at: Double, _ f: Double, _ v: Double, fall: Double) {
        for (k, a, d) in [(1.0, 1.0, 1.0), (2.0, 0.32, 0.6), (3.01, 0.16, 0.36), (4.18, 0.09, 0.22), (5.43, 0.05, 0.14)] where f * k < 18_000 { tone(at, fall * 6, from: f * k, to: f * k, v * a, fall: fall * d, attack: 0.002, release: 0.05) }
    }
    /// 마림바처럼 둥근 소리.
    mutating func wood(_ at: Double, _ f: Double, _ v: Double, fall: Double) {
        for (k, a, d) in [(1.0, 1.0, 1.0), (3.93, 0.22, 0.28), (9.2, 0.06, 0.1)] where f * k < 18_000 { tone(at, fall * 6, from: f * k, to: f * k, v * a, fall: fall * d, attack: 0.0025, release: 0.04) }
    }
    /// 여러 배음을 쌓은 나팔 소리. 세게 불 때 밝아졌다가 부드러워진다.
    mutating func brass(_ at: Double, _ dur: Double, _ f: Double, _ v: Double) {
        for k in 1...9 where f * Double(k) < 12_000 {
            let h = Double(k)
            var p = 0.0
            add(at, dur) { t in
                p += 2 * .pi * f * h * (1 + 0.0035 * sin(2 * .pi * 5.4 * t) * min(1, t / 0.4)) / Self.rate
                let open = min(1, t / (0.012 + 0.006 * h)), hold = exp(-t * (0.9 + 0.55 * h))
                return sin(p + h) * v / pow(h, 0.85) * open * hold * min(1, max(0, (dur - t) / min(0.3, dur * 0.4)))
            }
        }
    }
    /// 튕긴 용수철. 높이가 출렁이며 가라앉는다.
    mutating func spring(_ at: Double, _ dur: Double, _ v: Double) {
        var p = 0.0
        add(at, dur) { t in
            let f = 190 + 120 * exp(-t * 2.2) + 95 * exp(-t * 3) * sin(2 * .pi * (15 * t - 4.5 * t * t))
            p += 2 * .pi * f / Self.rate
            return (sin(p) + 0.45 * sin(2 * p) + 0.22 * sin(3 * p)) * v * exp(-t * 3.6) * min(1, t / 0.003) * min(1, (dur - t) / 0.05)
        }
    }
    mutating func snare(_ at: Double, _ v: Double) {
        tone(at, 0.09, from: 230, to: 170, v * 0.6, fall: 0.028); noise(at, 0.1, from: 2600, to: 1900, v * 0.8, width: 1.5) { exp(-$0 * 5.5) }
    }
    /// 바람 소리. 거르는 높이가 from에서 to로 움직인다. env에는 지난 정도(0~1)를 준다.
    mutating func noise(_ at: Double, _ dur: Double, from: Double, to: Double, _ v: Double, width: Double, _ env: (Double) -> Double) {
        let a = Int(at * Self.rate), n = min(s.count - a, Int(dur * Self.rate))
        guard n > 0 else { return }
        var low = 0.0, band = 0.0
        for i in 0..<n {
            let u = Double(i) / Double(n), g = tan(.pi * min(18_000, from * pow(to / from, u)) / Self.rate), k = width
            let high = (white() - (k + g) * band - low) / (1 + g * (g + k)), b = band + g * high, l = low + g * b
            band = b + g * high; low = l + g * b
            s[a + i] += b * k * v * env(u) * min(1, Double(i) / 24) * min(1, Double(n - i) / 200)
        }
    }
    /// 어느 소리나 비슷한 크기로 들리게 맞춘다. 끝은 조용히 닫는다.
    func finish() -> [Float] {
        var out = s
        let mean = out.reduce(0, +) / Double(max(1, out.count))
        let tail = Double(out.count) * 0.25
        for i in out.indices { out[i] = (out[i] - mean * min(1, Double(i) / 200)) * (1 - pow(max(0, 1 - Double(out.count - 1 - i) / tail), 2)) }
        let top = out.map(abs).max() ?? 0, box = 882
        // 짧은 소리는 가장 센 0.1초로, 긴 소리는 전체로 크기를 잰다.
        var loud = 0.0
        for a in stride(from: 0, to: out.count, by: box) { let b = min(out.count, a + box * 5); loud = max(loud, out[a..<b].reduce(0) { $0 + $1 * $1 } / Double(box * 5)) }
        guard top > 0, loud > 0 else { return out.map { _ in 0 } }
        let gain = min(0.84 / top, 0.2 / loud.squareRoot())
        return out.map { Float($0 * gain) }
    }
}
