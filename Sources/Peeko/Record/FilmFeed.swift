import AVFoundation
import ScreenCaptureKit

/// 새 장면을 그대로 받으면 안 되는 까닭. 지금의 사실에서 셈해 한꺼번에 바꾸며(WindowRig.push), 하나씩 켜고 끄지 않는다.
enum FilmHold: CaseIterable {
    /// 창이 숨어 있다. 마지막 장면을 지킨다.
    case hidden
    /// 창이 넘어간 화면을 아직 찍지 않는다. 마지막 장면을 지킨다.
    case moving
    /// 아직 빼지 못한 창이 위에 겹쳐 있거나, 탭이 바뀌어 옛 창을 찍고 있다. 창의 장면만 받지 않는다.
    case covered
    /// 얹는 것을 아직 옛 화면에서 찍는다. 얹는 것만 받지 않는다.
    case crowning
}

/// 창 녹화에 쓰는 여러 스트림의 장면을 받아 영상 한 줄로 만든다. 소리는 따로 온다(WindowRig.voice). 녹화하는 큐에서만 만진다.
final class FilmFeed {
    typealias Source = ObjectIdentifier
    /// 찍는 화면에 딸린 것. 화면이 바뀌면 함께 바뀐다.
    struct Stand { var display: CGDirectDisplayID, screen: CGSize, ask: () -> CGRect? }
    struct Top { var source: Source, kind: FilmMixer.Extra, frame: () -> CGRect? }

    let mixer: FilmMixer
    /// 창을 찍는 스트림. 다른 스트림의 장면은 받지 않는다.
    private(set) var current: Source?
    /// 첫 장면이 오면 갈아탈 스트림.
    private(set) var next: (source: Source, stand: Stand?)?
    var tops: [Top] = [], step = 1.0 / 60, cleanStep = 1.0 / 60
    var holds: Set<FilmHold> { get { mixer.holds } set { mixer.holds = newValue } }
    /// 만든 장면을 적는 곳.
    var show: (_ main: CVPixelBuffer, _ clean: CVPixelBuffer?, CMTime) -> Void = { _, _, _ in }
    /// 일시정지 중인지와, 포인터 없는 것도 만드는지.
    var paused: () -> Bool = { false }, twice: () -> Bool = { false }
    private let queue: DispatchQueue
    private var mixed = -Double.infinity, cleaned = -Double.infinity, late: CMTime?, turn = 0, closed = false

    init(_ mixer: FilmMixer, from: Source, on queue: DispatchQueue) { self.mixer = mixer; current = from; self.queue = queue }

    // MARK: 갈아타기

    /// stand는 다른 화면이나 다른 창으로 옮길 때만 준다.
    func turn(to s: Source, stand: Stand?) { if !closed { next = (s, stand) } }
    /// 갈아타지 못했으면 그만둔다. 갈아탔는지 돌려준다.
    func settle(_ s: Source) -> Bool { if next?.source == s { next = nil }; return !closed && current == s }
    /// 늦게 온 것이 끝난 파일에 들어가지 않게 한다.
    func close() { closed = true; current = nil; next = nil; late = nil }

    // MARK: 받기

    func take(_ buffer: CVPixelBuffer, box: CGRect?, at t: CMTime, from s: Source) {
        guard !closed else { return }
        if let n = next, s == n.source { current = s; next = nil; if let stand = n.stand { mixer.move(to: stand) } }
        let top = tops.first { $0.source == s }
        guard top != nil || s == current else { return }
        let layer = FilmMixer.Layer(buffer: buffer, density: CGFloat(CVPixelBufferGetWidth(buffer)) / max(1, mixer.screen.width))
        if let top {
            guard mixer.wears else { return }
            // 화면 끝에 걸치면 테두리가 잘려서 오므로 그때만 따로 묻는다.
            let inside = box.map { CGRect(origin: .zero, size: mixer.screen).insetBy(dx: 1, dy: 1).contains($0) } ?? false
            mixer.extras[top.kind] = .init(layer: layer, frame: top.kind == .pointer ? nil : inside ? box : top.frame() ?? box)
        } else { guard mixer.take(layer, bounds: box, at: t.seconds) else { return } }
        mix(at: t)
    }
    /// 소리를 받는 스트림.
    var voice: Source?
    /// 얹는 것을 찍는 스트림이 멎었으면 그것만 빼고 이어 간다. 창이나 소리가 멎어 녹화를 끝내야 하면 true.
    func lost(_ s: Source) -> Bool {
        if let i = tops.firstIndex(where: { $0.source == s }) { mixer.extras[tops[i].kind] = nil; tops.remove(at: i); return false }
        return s == current || s == voice
    }

    // MARK: 한 장으로

    /// 새 장면이 오지 않아도 다시 볼 것이 있으면 만든다. 창이 멈추면 장면이 오지 않기 때문이다.
    func retry(at t: CMTime) { if !closed, !paused(), mixer.retry(at: t.seconds) { mix(at: t, now: true) } }
    /// 멈췄다 이을 때 지금 모습부터 담는다.
    func again(at t: CMTime) { if mixer.base != nil { mix(at: t, now: true) } }
    /// 겹이 따로 오므로 한 장면 사이에 두 번 만들지 않는다. 건너뛴 것은 조금 뒤에 만들어 마지막 모습을 놓치지 않는다.
    private func mix(at t: CMTime, now: Bool = false) {
        guard !closed, mixer.draws, !paused() else { late = nil; return }
        guard now || t.seconds - mixed >= step * 0.7 else {
            if late == nil { let mine = turn; queue.asyncAfter(deadline: .now() + step) { [self] in if turn == mine, let l = late { late = nil; mix(at: l, now: true) } } }
            late = t; return
        }
        late = nil; turn += 1
        let both = twice() && t.seconds - cleaned >= cleanStep * 0.7
        guard let out = mixer.mix(clean: both) else { return }
        // 겹의 시각이 조금씩 엇갈려도 뒤로 가지 않는다.
        let at = mixed.isFinite ? max(t, CMTime(seconds: mixed + 0.001, preferredTimescale: 1_000_000)) : t
        mixed = at.seconds; if both { cleaned = mixed }
        show(out.main, out.clean, at)
    }
}
