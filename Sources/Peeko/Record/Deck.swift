import AVFoundation

/// 편집 창의 재생을 혼자 맡는다. 재생기는 여기 밖에서 만질 수 없다.
///
/// - 하고 싶은 것(`wants`)과 하고 있는 것(`phase`)을 나눈다. 재생을 눌렀는데 아직 준비 중이면, 준비가 끝나는 대로 스스로 시작한다.
/// - 멈춰 있으면 늘 다음 재생을 준비해 둔다. 멈추든, 옮기든, 영상을 바꿔 끼우든 모두 같은 준비(`prepare`)를 거쳐 `set`이 된다.
/// - 재생은 `set`에서만, 시작할 때를 정해서 시작한다. 그래서 화면과 소리와 얼굴이 한 자리에서 함께 떠난다.
/// - 지금의 때는 `now` 하나다. 재생선, 숫자, 줌, 자막, 포인터, 얼굴이 모두 이것을 본다.
///
/// - 빠르기와 방향(`pace`)도, 되풀이할 구간(`over`)도 여기서 정한다. 멈추면 보통 빠르기로 돌아온다.
///
/// 때는 모두 이은 때다.
@MainActor
final class Deck {
    enum Phase { case preparing, set, rolling }
    /// 소리가 나오기까지 0.06초쯤 걸린다. 더 짧으면 앞소리가 빠지고, 더 길면 늦게 움직이는 느낌이 난다.
    static let lead = 0.06

    private(set) var phase = Phase.preparing
    private(set) var wants = false { didSet { if !wants { pace = 1; over = nil }; if wants != oldValue { turned(wants) } } }
    /// 1이 보통 빠르기, 음수는 거꾸로.
    private(set) var pace = 1.0 { didSet { if pace != oldValue { quiet(); geared() } } }
    /// 되풀이하는 구간.
    private(set) var over: ClosedRange<Double>? { didSet { if (over == nil) != (oldValue == nil) { geared() } } }
    private var whole = 0.0...0.0
    /// 멈춰 있는 자리.
    private(set) var at: Double
    /// 영상을 바꿔 끼운 횟수.
    private(set) var loads = 0
    /// 재생하고 멈추는 것이 바뀌면, 그리고 재생기가 스스로 간 자리를 알릴 때 부른다. 바꿔 끼울 때는 자리를 알리지 않는다. 고친 뒤의 이은 때는 앞 영상의 때와 다르다.
    var turned: (Bool) -> Void = { _ in }, moved: (Double) -> Void = { _ in }
    /// 빠르기나 되풀이가 바뀌면, 그리고 되풀이하려고 처음으로 돌아가면 부른다. 돌아갈 때 구간을 새로 알려 주면 그것을 따른다.
    var geared: () -> Void = {}, again: (ClosedRange<Double>) -> ClosedRange<Double> = { $0 }

    private var player: AVPlayer, face: AVPlayer?
    private var job: Task<Void, Never>?, stale = false, begins = 0.0, paired = 0.0
    private var beat: Any?, rate: NSKeyValueObservation?, closed = false

    init(_ item: AVPlayerItem) { player = AVPlayer(playerItem: item); at = 0; watch(); prepare() }

    var rolling: Bool { phase == .rolling }
    /// 다른 자리에서 떠나라고 해 두면, 떠날 때까지 재생기가 옛 자리를 알릴 때가 있다. 그동안은 떠날 자리가 지금이다.
    /// 재생기의 시계는 떠난 직후 소리 장치에 맞추느라 몇 ms 물러날 때가 있다. 그때는 따라올 때까지 기다려, 가던 쪽과 반대로 가지 않는다.
    var now: Double {
        guard rolling, !waiting else { return at }
        return reach()
    }
    private func reach() -> Double {
        let t = max(0, player.currentTime().seconds)
        far = pace < 0 ? min(far, t) : max(far, t); return far
    }
    /// 이번에 떠난 뒤로 가장 멀리 간 자리.
    private var far = 0.0
    private var waiting: Bool { Self.clock < begins }
    var item: AVPlayerItem? { player.currentItem }
    var hasFace: Bool { face != nil }
    var muted = false { didSet { quiet() } }
    /// 거꾸로 가거나 두 배보다 빠르면 소리가 알아들을 수 없게 부서진다.
    private func quiet() { let q = muted || pace < 0 || pace > 2; if player.isMuted != q { player.isMuted = q } }

    // MARK: 하는 일

    /// 영상을 바꿔 끼운다. 멈춘 채로 그 자리를 준비한다.
    func load(_ item: AVPlayerItem, at u: Double) {
        drop(); unwatch()
        player = AVPlayer(playerItem: item); loads += 1; at = max(0, u); quiet()
        watch(); prepare()
    }
    func load(face item: AVPlayerItem?) {
        face?.pause()
        face = item.map { let p = AVPlayer(playerItem: $0); p.isMuted = true; p.actionAtItemEnd = .pause; p.automaticallyWaitsToMinimizeStalling = false; return p }
        if !rolling { prepare() }
    }
    /// 자리를 옮긴다. 재생하고 있었으면 옮긴 자리에서 이어 간다. 이어서 여러 번 부르면 마지막 자리만 따라간다.
    func cue(_ u: Double) {
        if rolling { halt() }
        // 되풀이하는 구간 밖으로 옮기면 거기서부터 그냥 이어 간다.
        if let o = over, u < o.lowerBound - 0.02 || u > o.upperBound - 0.02 { over = nil; limit(whole) }
        at = max(0, u); prepare()
    }
    func play(from start: Double, until end: Double, pace p: Double = 1, over r: ClosedRange<Double>? = nil) {
        guard !closed, !wants else { return }
        whole = start...max(start, end); over = r; limit(r ?? whole); pace = p; wants = true
        if phase == .set { roll(from: nil, host: Self.clock + Self.lead) }
    }
    /// 재생하는 채로 빠르기와 방향을 바꾼다. 준비 중이면 떠날 때 그 빠르기로 떠난다.
    func shift(_ p: Double) {
        guard wants, p != pace else { return }
        // 빠르기만 바꾸면 재생기가 가던 쪽으로 0.12초쯤 더 갔다가 바뀐다. 지금 자리에서 떠날 때를 정해 다시 떠나면 어긋나지 않는다.
        let u = now
        pace = p
        if rolling { roll(from: u, host: Self.clock + Self.lead) }
    }
    /// 멈추고, 멈춘 자리에서 다음 재생을 준비한다.
    func stop() {
        guard wants || rolling else { return }
        if rolling { let left = !waiting; halt(); if left { at = reach() }; moved(at); prepare() }
        wants = false
    }
    func close() { drop(); unwatch(); closed = true }

    /// 녹음처럼 시작할 때를 밖에서 정할 때: 그 자리에 다 준비될 때까지 기다린다.
    func arm(at u: Double, until end: Double) async -> Bool {
        stop(); cue(u); limit(0...max(0, end))
        for _ in 0..<600 where phase != .set { if closed || Task.isCancelled || item?.status == .failed { return false }; try? await Task.sleep(for: .milliseconds(5)) }
        return phase == .set
    }
    /// 컴퓨터의 시계로 host에 그 자리에서 떠난다.
    func roll(from u: Double?, host: Double) {
        guard !closed, ready else { return }
        if phase == .preparing { job?.cancel(); job = nil; player.currentItem?.cancelPendingSeeks() }
        if let u { at = u }
        player.automaticallyWaitsToMinimizeStalling = false
        let h = CMTime(seconds: host, preferredTimescale: 1_000_000_000)
        begins = host; far = at; phase = .rolling; wants = true
        // 준비해 둔 자리에서 떠날 때는 때를 다시 적지 않는다. 적으면 이미 준비한 것을 버린다.
        player.setRate(Float(pace), time: u.map(Self.time) ?? .invalid, atHostTime: h)
        if let f = face, reaches(f, at) { paired = host; f.setRate(Float(pace), time: Self.time(at), atHostTime: h) }
    }

    // MARK: 준비

    private var ready: Bool { player.status == .readyToPlay && player.currentItem?.status == .readyToPlay }
    private func prepare() {
        guard !closed else { return }
        phase = .preparing; stale = true
        guard job == nil else { return }
        let p = player
        job = Task { [weak self] in
            while let self, !self.ready {
                if p.status == .failed || p.currentItem?.status == .failed { self.job = nil; self.wants = false; return }
                try? await Task.sleep(for: .milliseconds(5)); if Task.isCancelled { return }
            }
            while let self, self.stale {
                self.stale = false
                // 기다리지 않게 해 둔 재생기는 멈춘 채 옮기면 끝나지 않을 때가 있다.
                p.automaticallyWaitsToMinimizeStalling = true
                let t = Self.time(self.at)
                self.face?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
                await p.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.job = nil; self.phase = .set
            p.automaticallyWaitsToMinimizeStalling = false
            // 여기서 preroll은 하지 않는다. 멈춘 화면이 앞의 다른 장면으로 바뀌고, 시작이 빨라지지도 않는다.
            if self.wants { self.roll(from: nil, host: Self.clock + Self.lead) }
        }
    }
    private func halt() { player.pause(); face?.pause(); phase = .preparing }
    /// 하던 준비와 재생을 모두 버린다.
    private func drop() { job?.cancel(); job = nil; halt(); wants = false }
    private func limit(_ r: ClosedRange<Double>) {
        player.currentItem?.forwardPlaybackEndTime = Self.time(r.upperBound)
        player.currentItem?.reversePlaybackEndTime = Self.time(r.lowerBound)
    }
    /// 구간의 끝에 닿았다. 되풀이하고 있으면 가던 쪽의 처음에서 다시 떠난다.
    private func arrive() {
        guard let o = over, wants else { stop(); return }
        let r = again(o); over = r; halt(); limit(r)
        at = pace < 0 ? r.upperBound : r.lowerBound; moved(at); prepare()
    }

    // MARK: 지켜보기

    private func unwatch() { if let beat { player.removeTimeObserver(beat) }; beat = nil; rate = nil }
    private func watch() {
        let p = player
        p.actionAtItemEnd = .pause
        beat = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.rolling { self.moved(self.now) } }
        }
        // 끝에 닿으면 재생기가 저절로 멈춘다. 알림은 다른 스레드에서 늦게 올 수 있어 그때도 멈춰 있는지 다시 본다.
        rate = p.observe(\.rate) { [weak self] p, _ in
            Task { @MainActor in if let self, self.player === p, self.rolling, p.rate == 0 { self.arrive() } }
        }
    }
    /// 얼굴은 따로 재생되니, 어긋난 만큼만 바로잡는다. 화면을 그릴 때마다 부른다.
    func pair() {
        guard rolling, let f = face, player.timeControlStatus == .playing else { return }
        let t = player.currentTime(), host = Self.clock
        guard f.rate == 0 || abs(f.currentTime().seconds - t.seconds) > 0.045 * max(1, abs(pace)), reaches(f, t.seconds), host >= begins, host - paired > 0.25 else { return }
        paired = host
        f.setRate(Float(pace), time: t, atHostTime: CMTime(seconds: host, preferredTimescale: 1_000_000_000))
    }
    /// 얼굴 영상이 먼저 끝났으면 마지막 장면에 둔다.
    private func reaches(_ f: AVPlayer, _ t: Double) -> Bool {
        guard f.currentItem?.status == .readyToPlay else { return false }
        return f.currentItem?.duration.seconds.isFinite != true || t < f.currentItem!.duration.seconds - 0.05
    }

    // MARK: 화면

    /// 영상이나 얼굴을 보여 줄 층. 바꿔 끼우면 새로 만들어야 한다.
    func screen(face onFace: Bool = false) -> AVPlayerLayer { AVPlayerLayer(player: onFace ? face : player) }
    func isOn(_ l: AVPlayerLayer, face onFace: Bool = false) -> Bool { l.player === (onFace ? face : player) }

    static var clock: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    private static func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600_000) }

    /// 점검에서 재생기가 실제로 어떤지 볼 때만 쓴다.
    var bench: (film: AVPlayer, face: AVPlayer?) { (player, face) }
    var leaves: Double { begins }
}
