import AppKit
import ScreenCaptureKit

/// 창 하나를 찍는 장치. 창을 지켜보고, 찍는 설정을 그때그때 맞추고, 창과 얹는 것의 스트림을 켜고 끈다.
///
/// 무슨 일이 생기든 하는 일은 하나다. 지금 찍어야 하는 것(Need)과 지금 찍고 있는 것(Setup)을 견주어, 다르면 새 스트림으로 갈아탄다.
/// 갈아타는 동안 무엇을 받지 말아야 하는지(FilmHold)도 그 둘에서 셈한다. 사건마다 값을 따로 켜고 끄지 않으므로 하나를 빠뜨려 멈춘 채로 남지 않는다.
@MainActor
final class WindowRig {
    /// 찍는 화면. 크기나 배율이 바뀌어도 다른 화면으로 본다.
    struct Place: Equatable {
        var id: CGDirectDisplayID, size: CGSize, scale: CGFloat, fps: Int
        @MainActor static func of(_ s: NSScreen, fps: Int) -> Place { Place(id: s.displayID, size: s.frame.size, scale: s.backingScaleFactor, fps: fps) }
    }
    /// 지금 찍고 있는 것.
    struct Setup: Equatable {
        var window: CGWindowID, place: Place
        /// 뺀 창과, 뺄지 남길지 정할 때 이미 알던 앱.
        var strangers: Set<CGWindowID>, known: Set<pid_t>
        /// 얹는 것을 찍는 화면.
        var crown: Place
    }
    /// 지금 찍어야 하는 것.
    struct Need {
        var window: CGWindowID, place: Place, crowd: FilmCrowd, seen = true
        /// 켜졌지만 아직 살피지 않은 앱. 창을 띄우기 전에 미리 뺀다.
        var launched = Set<pid_t>()

        /// 새 스트림으로 바꿔야 하는지.
        func outgrows(_ s: Setup) -> Bool { window != s.window || place != s.place || !crowd.strangers.isSubset(of: s.strangers) || !crowd.owners.isSubset(of: s.known) || !launched.isEmpty }
        func holds(_ s: Setup) -> Set<FilmHold> {
            var h = Set<FilmHold>()
            if !seen { h.insert(.hidden) }
            if place != s.place { h.insert(.moving) }
            if window != s.window || !crowd.strangers.subtracting(s.strangers).isDisjoint(with: crowd.covers) || !crowd.guests.isSubset(of: s.known) { h.insert(.covered) }
            if place != s.crown { h.insert(.crowning) }
            return h
        }
    }
    /// 새 장면을 담지 못하고 마지막 장면만 남아 있는 동안.
    struct Still {
        private var since: Double?
        mutating func see(_ holds: Set<FilmHold>, at t: Double) { since = holds.isDisjoint(with: [.hidden, .moving, .covered]) ? nil : since ?? t }
        /// 영상을 끝낼 때. 보이다가 닫혔으면 마지막 장면만 남은 동안을 빼고, 일부러 숨겨 두었다가 닫혔으면 닫힌 때(t)까지 담는다.
        /// 오래 막혀 있었으면 그동안의 소리를 잃지 않게 빼지 않는다.
        func end(_ t: Double, kept: Bool) -> Double { since.map { kept || t - $0 > 3 ? t : min(t, $0) } ?? t }
    }
    /// 녹화기가 정하는 것들.
    struct Gear {
        /// 스트림을 만들어 녹화하는 큐에 잇는다.
        var stream: (SCContentFilter, SCStreamConfiguration, [SCStreamOutputType]) throws -> SCStream
        /// 받을 소리와, 소리에 관한 설정을 채우는 일.
        var sounds: [SCStreamOutputType], tune: (SCStreamConfiguration) -> Void
        /// 창 위에 얹을 우리 창들. 창을 따라가는 것이 떨리지 않게 하나씩 따로 찍는다.
        var extras: () -> [(FilmMixer.Extra, Set<CGWindowID>)]
        /// 내 모습이 붙은 구석.
        var corner: () -> CGPoint
        var rate: Int
    }

    let watch: WindowWatch, seat: FilmSeat
    private(set) var feed: FilmFeed?
    /// 창을 찍는 스트림.
    private(set) var stream: SCStream?
    /// 소리만 받는 스트림. 같은 앱의 창을 하나라도 빼면 macOS가 그 앱의 소리를 통째로 끊으므로 화면과 따로 받는다. 화면을 갈아타도 소리는 끊기지 않는다.
    private var voice: SCStream?
    var target: FilmTarget { watch.target }
    var onMove: (CGRect) -> Void = { _ in }, onState: (WindowWatch.State) -> Void = { _ in }, onTurn: (FilmTarget) -> Void = { _ in }
    private let gear: Gear, queue: DispatchQueue
    /// 창이 닫혔으면 영상을 끝낼 때. 닫힌 줄은 조금 뒤에야 알므로 그 사이를 뺀다.
    var closed: Double? { watch.ended.map { still.end($0, kept: watch.kept) } }
    private var still = Still(), setup: Setup, launched = Set<pid_t>(), crowns: [(kind: FilmMixer.Extra, stream: SCStream)] = []
    private var settling: Task<Void, Never>?, launch: NSObjectProtocol?, ended = false

    init(_ watch: WindowWatch, gear: Gear, on queue: DispatchQueue) throws {
        guard let on = Self.home(of: watch.frame) else { throw CaptureError(L("녹화할 창이 닫혔습니다.")) }
        self.watch = watch; self.gear = gear; self.queue = queue
        let place = Place.of(on, fps: Pace.fit(gear.rate, on.maximumFramesPerSecond))
        seat = FilmSeat(watch.frame.size, density: place.scale)
        setup = Setup(window: watch.target.id, place: place, strangers: [], known: [], crown: place)
    }
    var fps: Int { setup.place.fps }

    /// 창이 가장 많이 걸친 화면.
    static func home(of r: CGRect) -> NSScreen? {
        func part(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.isNull ? 0 : i.width * i.height }
        return NSScreen.screens.max { part($0) < part($1) }
    }

    /// 창에 딸려 보이는 것을 둘 자리. 창이 화면 밖으로 나가면 같은 크기로 화면 안에 들인다. 화면 밖은 찍히지 않아, 창에 그대로 붙여 두면 함께 잘린다.
    static func kept(_ r: CGRect, in s: CGRect? = nil) -> CGRect {
        guard let s = s ?? home(of: r)?.frame else { return r }
        return CGRect(x: max(s.minX, min(r.minX, s.maxX - r.width)), y: max(s.minY, min(r.minY, s.maxY - r.height)), width: r.width, height: r.height)
    }

    // MARK: 켜고 끄기

    /// 장면을 받을 준비를 한다. 아직 찍지는 않는다.
    func prepare(dark: Bool) async throws -> FilmFeed {
        let place = setup.place, crowd = watch.crowd, content = try await Capture.content(all: true)
        guard let display = content.displays.first(where: { $0.displayID == place.id }) else { throw CaptureError(L("창이 있는 화면을 찾을 수 없습니다.")) }
        let window = target.id, stand = stand(place, window)
        guard let at = stand.ask() else { throw CaptureError(L("녹화할 창이 닫혔습니다.")) }
        let stream = try film(target, on: display, place, crowd.strangers, content), mixer = FilmMixer(seat, at: at, dark: dark)
        mixer.move(to: stand); mixer.popups = crowd.popups; mixer.corner = gear.corner()
        let feed = FilmFeed(mixer, from: ObjectIdentifier(stream), on: queue)
        feed.step = 1 / Double(place.fps)
        setup = Setup(window: window, place: place, strangers: crowd.strangers, known: crowd.owners.union(content.applications.map(\.processID)), crown: place)
        // 얹을 것을 찍지 못해도 창은 녹화한다.
        for (kind, ids) in gear.extras() {
            guard let s = try? gear.stream(Capture.filter(ours: ids, on: display, content: content), bare(place, cursor: kind == .pointer), [.screen]) else { continue }
            crowns.append((kind, s)); feed.tops.append(.init(source: ObjectIdentifier(s), kind: kind, frame: ids.first.map { Self.asker($0, place.id) } ?? { nil }))
        }
        if !gear.sounds.isEmpty {
            let c = SCStreamConfiguration(); c.width = 2; c.height = 2; c.minimumFrameInterval = CMTime(value: 1, timescale: 1); gear.tune(c)
            let s = try gear.stream(Capture.filter(voice: target, on: display, content: content), c, gear.sounds)
            voice = s; feed.voice = ObjectIdentifier(s)
        }
        self.stream = stream; self.feed = feed
        return feed
    }
    /// 소리와 얹는 것부터 켜고 창을 찍는다. 그래야 첫 장면에 포인터가 있고 첫소리가 빠지지 않는다.
    func start() async throws {
        try await voice?.startCapture()
        for c in crowns { do { try await c.stream.startCapture() } catch { let id = ObjectIdentifier(c.stream); queue.async { [feed] in _ = feed?.lost(id) } } }
        guard let stream else { throw CaptureError(L("녹화할 창이 닫혔습니다.")) }
        try await stream.startCapture()
    }
    /// 녹화가 시작된 뒤부터 창을 따라간다.
    func follow() {
        watch.onMove = { [weak self] in self?.moved(to: $0) }
        watch.onState = { [weak self] s in self?.update(); self?.onState(s) }
        watch.onTurn = { [weak self] in self?.onTurn($0) }
        watch.onCrowd = { [weak self] _ in self?.update() }
        watch.onTick = { [weak self] in
            guard let self, let feed else { return }
            queue.async { feed.retry(at: CMClockGetTime(CMClockGetHostTimeClock())) }
        }
        launch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if let pid { self?.launched.insert(pid) }; self?.update() }
        }
        watch.start(); update()
    }
    /// 더 따라가지 않는다. 스트림은 stop에서 끈다.
    func rest() {
        ended = true; watch.stop()
        if let launch { NSWorkspace.shared.notificationCenter.removeObserver(launch) }; launch = nil
        settling?.cancel()
    }
    func stop() async {
        rest()
        let all = [stream, voice].compactMap { $0 } + crowns.map(\.stream)
        stream = nil; voice = nil; crowns = []
        for t in all.map({ s in Task { try? await s.stopCapture() } }) { _ = await t.value }
        // 갈아타던 것이 있으면 스스로 정리하고 끝난다.
        await settling?.value
    }

    // MARK: 맞추기

    private var need: Need {
        let place = Self.home(of: watch.frame).map { Place.of($0, fps: Pace.fit(gear.rate, $0.maximumFramesPerSecond)) } ?? setup.place
        return Need(window: target.id, place: place, crowd: watch.crowd, seen: watch.seen, launched: launched)
    }
    private func moved(to r: CGRect) {
        onMove(r)
        let ask = stand(setup.place, setup.window).ask, corner = gear.corner()
        queue.async { [feed] in feed?.mixer.corner = corner; if let r = ask() { feed?.mixer.asked = r } }
        update()
    }
    /// 무엇이든 달라졌을 때 부른다.
    private func update() {
        guard !ended else { return }
        push()
        if settling == nil, need.outgrows(setup) { settling = Task { await settle() } }
    }
    private func push() {
        let n = need, holds = n.holds(setup), popups = n.crowd.popups
        still.see(holds, at: Moment.now)
        queue.async { [feed] in feed?.holds = holds; feed?.mixer.popups = popups }
    }
    /// 맞을 때까지 되풀이한다. 안 되면 조금씩 더 쉬었다 다시 한다.
    private func settle() async {
        // 다 맞춘 것과 다음에 다시 맞출 수 있는 것 사이에 틈이 없게 한다.
        defer { settling = nil }
        var failed = 0
        while !ended, need.outgrows(setup) {
            if await change(to: need) { failed = 0 } else {
                failed += 1
                guard (try? await Task.sleep(for: .milliseconds(min(2000, 300 * failed)))) != nil else { return }
            }
        }
    }
    /// 찍는 도중에 뺄 것을 바꾸면 macOS가 반 초 넘게 화면을 멈춘다. 새로 하나 더 켜 두었다가 첫 장면이 오면 갈아탄다.
    private func change(to n: Need) async -> Bool {
        // 목록을 받는 사이에 뜬 앱을 이미 뺀 것으로 잘못 알지 않게, 먼저 본 것(n)만 뺀 것으로 친다.
        let target = target
        guard let feed, n.window == target.id, let content = try? await Capture.content(all: true), let display = content.displays.first(where: { $0.displayID == n.place.id }),
              let fresh = try? film(target, on: display, n.place, n.crowd.strangers, content) else { return false }
        // 새로 켜진 앱의 소리도 뺀다. 반 초쯤 걸리므로 화면이 기다리지 않게 따로 한다.
        if let voice, !Set(content.applications.map(\.processID)).isSubset(of: setup.known) {
            let f = Capture.filter(voice: target, on: display, content: content)
            Task { try? await voice.updateContentFilter(f) }
        }
        let id = ObjectIdentifier(fresh), moves = n.place != setup.place || n.window != setup.window, stand = stand(n.place, n.window), queue = queue
        queue.async { feed.turn(to: id, stand: moves ? stand : nil) }
        do {
            try await fresh.startCapture()
            for _ in 0..<100 where n.window == watch.target.id && queue.sync(execute: { feed.next != nil }) { try await Task.sleep(for: .milliseconds(20)) }
        } catch {}
        guard queue.sync(execute: { feed.settle(id) }), !ended, let old = stream else {
            // 그사이 탭이 바뀌었으면 실패가 아니다. 쉬지 않고 새 창으로 다시 맞춘다.
            Task { try? await fresh.stopCapture() }
            return ended || n.window != self.target.id
        }
        stream = fresh
        setup.window = n.window; setup.place = n.place; setup.strangers = n.crowd.strangers; setup.known = n.crowd.owners.union(content.applications.map(\.processID))
        launched.subtract(n.launched)
        push()
        try? await old.stopCapture()
        guard setup.crown != n.place else { return true }
        for (kind, ids) in gear.extras() {
            guard let s = crowns.first(where: { $0.kind == kind })?.stream else { continue }
            try? await s.updateConfiguration(bare(n.place, cursor: kind == .pointer))
            try? await s.updateContentFilter(Capture.filter(ours: ids, on: display, content: content))
            if let w = ids.first { let top = ObjectIdentifier(s), frame = Self.asker(w, n.place.id); queue.async { if let i = feed.tops.firstIndex(where: { $0.source == top }) { feed.tops[i].frame = frame } } }
        }
        setup.crown = n.place
        push()
        return true
    }

    // MARK: 찍는 설정

    /// 창은 화면에서 나머지를 모두 뺀 채로 찍는다.
    private func film(_ target: FilmTarget, on display: SCDisplay, _ p: Place, _ strangers: Set<CGWindowID>, _ content: SCShareableContent) throws -> SCStream {
        try gear.stream(Capture.filter(only: target, strangers: strangers, on: display, content: content), bare(p, cursor: false), [.screen])
    }
    /// 화면 전체를 비워 두고 찍는 설정.
    private func bare(_ p: Place, cursor: Bool) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = Int(p.size.width * p.scale); c.height = Int(p.size.height * p.scale)
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(p.fps))
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.colorSpaceName = CGColorSpace.sRGB; c.backgroundColor = .clear
        c.ignoreShadowsDisplay = true; c.queueDepth = 6; c.showsCursor = cursor
        return c
    }
    private func stand(_ p: Place, _ window: CGWindowID) -> FilmFeed.Stand { .init(display: p.id, screen: p.size, ask: Self.asker(window, p.id)) }
    private nonisolated static func asker(_ id: CGWindowID, _ display: CGDirectDisplayID) -> () -> CGRect? {
        { SeenWindow.one(id).map { let o = CGDisplayBounds(display).origin; return $0.frame.offsetBy(dx: -o.x, dy: -o.y) } }
    }
}
