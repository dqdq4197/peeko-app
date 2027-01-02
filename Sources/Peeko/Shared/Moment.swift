import AppKit
import SwiftUI

/// 앱의 시계. 기다리거나 흐르는 것은 모두 이것으로 잰다.
///
/// 평소에는 컴퓨터의 시계 그대로다. 점검에서는 손으로 넘긴다. 화면이 한 장 지나가고 뒤의 일도 한 번 돌 때마다 많아야 한 장만큼 흐르므로,
/// 컴퓨터가 느리면 앱의 시간도 함께 느려진다. 그래서 어느 Mac에서 돌려도 앱이 겪는 차례가 같다.
@MainActor
enum Moment {
    private static var hand: Double?, due: [(at: Double, id: Int, run: @MainActor () -> Void)] = [], count = 0, last = 0.0
    static let frame = 1.0 / 60

    static var now: Double { hand ?? CACurrentMediaTime() }
    static var held: Bool { hand != nil }
    static var date: Date { hand.map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date() }

    /// 지금 다루는 누름이 실제로 일어난 때. 앱이 바빠 늦게 다뤄도 누른 사이의 간격이 늘어나지 않는다.
    /// 마우스에서 온 것이 아니면 남아 있는 옛 일의 때를 읽지 않는다.
    static var pressed: Double {
        if let hand { return hand }
        guard let e = NSApp.currentEvent, e.type == .leftMouseUp || e.type == .leftMouseDown else { return now }
        return e.timestamp
    }

    static func after(_ s: Double, _ run: @escaping @MainActor () -> Void) {
        guard let hand else { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated(run) }; return }
        count += 1; due.append((hand + max(0, s), count, run))
    }
    static func after(_ s: Double, _ work: DispatchWorkItem) { after(s) { if !work.isCancelled { work.perform() } } }
    /// 취소되면 곧바로 끝내고 알린다.
    static func wait(_ s: Double) async throws {
        guard hand != nil else { return try await Task.sleep(for: .seconds(s)) }
        // 앱이 기다려도 시계는 넘어간다. 점검이 앱의 일을 기다리기만 할 때 서로 기다리다 멈추지 않는다.
        try await run(s)
    }
    /// s초마다 되풀이한다. 돌려받은 것을 놓거나 멈추면 끝난다.
    static func every(_ s: Double, _ run: @escaping @MainActor () -> Void) -> Rhythm {
        let r = Rhythm()
        if hand == nil {
            let t = Timer(timeInterval: s, repeats: true) { [weak r] t in if r?.live == true { MainActor.assumeIsolated(run) } else { t.invalidate() } }
            RunLoop.main.add(t, forMode: .common); r.timer = t
        } else { again(s, r, run) }
        return r
    }
    private static func again(_ s: Double, _ r: Rhythm, _ run: @escaping @MainActor () -> Void) {
        after(s) { [weak r] in guard let r, r.live else { return }; run(); if r.live { again(s, r, run) } }
    }
    @MainActor final class Rhythm {
        fileprivate var live = true, timer: Timer?
        func invalidate() { live = false; timer?.invalidate(); timer = nil }
    }

    // MARK: 점검

    /// 점검을 시작할 때 한 번 부른다. 그 뒤로는 pass로만 흐른다.
    static func hold() { if hand == nil { last = CACurrentMediaTime(); hand = last } }
    /// 앱의 시간으로 ms만큼 지나가게 한다.
    static func pass(_ ms: Int) async {
        guard hand != nil else { try? await Task.sleep(for: .milliseconds(ms)); return }
        try? await run(Double(ms) / 1000)
    }
    /// 그림을 만드느라 화면이 s초 멈춘 것을 흉내 낸다. 그동안 울릴 것은 멈춤이 끝난 뒤에 울린다.
    static func stall(_ s: Double) { if let h = hand { hand = h + s } }
    private static var waiting: [Int: (end: Double, go: CheckedContinuation<Void, Error>)] = [:], turning = false
    /// 기다리는 쪽은 줄만 서고, 시계는 turn 한 곳에서만 넘긴다. 저마다 넘기면 함께 기다리는 수만큼 빨리 흘러,
    /// 느린 컴퓨터에서는 짧은 움직임이 보기도 전에 끝난다.
    private static func run(_ s: Double) async throws {
        try Task.checkCancellation()
        count += 1; let id = count, end = now + s
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                waiting[id] = (end, c)
                if !turning { turning = true; Task { await turn() } }
            }
        } onCancel: { Task { @MainActor in waiting.removeValue(forKey: id)?.go.resume(throwing: CancellationError()) } }
    }
    private static func turn() async {
        while let next = waiting.values.map(\.end).min() {
            let step = min(frame, max(0.001, next - now))
            try? await Task.sleep(for: .seconds(step))
            // 방금 깨운 쪽과 뒤의 일이 밀려 있으면 여기서 함께 기다린다.
            await Apart.run {}
            await Task.detached {}.value
            await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
            // 실제 시계보다 빨라지지 않는다.
            let real = CACurrentMediaTime()
            hand = now + max(0, min(step, real - last)); last = real
            fire(); Frames.beat()
            for (id, w) in waiting.filter({ $0.value.end - 0.0005 <= now }).sorted(by: { ($0.value.end, $0.key) < ($1.value.end, $1.key) }) { waiting[id] = nil; w.go.resume() }
        }
        turning = false
    }
    private static func fire() {
        while let i = due.indices.filter({ due[$0].at <= now }).min(by: { (due[$0].at, due[$0].id) < (due[$1].at, due[$1].id) }) { due.remove(at: i).run() }
    }
}

/// 화면이 한 장 넘어갈 때마다 부른다. 움직이는 것은 모두 이것으로 움직인다.
/// 평소에는 화면이 실제로 넘어갈 때, 점검에서는 앱의 시계가 한 장 흐를 때다.
@MainActor
final class Frames: NSObject {
    /// 한 장의 길이와 그 장이 보일 때.
    typealias Step = (long: Double, at: Double)
    private struct Held { weak var it: Frames? }
    private static var all: [Held] = []
    private var link: CADisplayLink?, last = 0.0
    private let run: (Step) -> Void
    private weak var view: NSView?
    private var bound = false

    init(_ view: NSView, _ run: @escaping (Step) -> Void) {
        self.run = run; self.view = view; bound = true; super.init()
        begin(Moment.held ? nil : view.displayLink(target: self, selector: #selector(tick)))
    }
    init(_ screen: NSScreen, fast: Bool = false, _ run: @escaping (Step) -> Void) {
        self.run = run; super.init()
        let l = Moment.held ? nil : screen.displayLink(target: self, selector: #selector(tick))
        if fast { l?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) }
        begin(l)
    }
    private func begin(_ l: CADisplayLink?) {
        if let l { l.add(to: .main, forMode: .common); link = l } else { last = Moment.now; Self.all.append(Held(it: self)) }
    }
    @objc private func tick(_ l: CADisplayLink) { run((l.targetTimestamp - l.timestamp, l.targetTimestamp)) }
    func invalidate() { link?.invalidate(); link = nil; Self.all.removeAll { $0.it == nil || $0.it === self } }

    /// 창이 화면에 있는지. 점검에서는 쓰는 사람에게 보이지 않게 밖에 둔 창도 있는 것으로 친다.
    static var seen: (NSWindow) -> Bool = { $0.screen != nil }
    fileprivate static func beat() {
        for h in all {
            guard let f = h.it, all.contains(where: { $0.it === f }) else { continue }
            let now = Moment.now, long = now - f.last
            // 화면에 없는 창은 macOS도 부르지 않는다.
            guard long > 0, !f.bound || f.view?.window.map({ $0.isVisible && seen($0) }) == true else { f.last = now; continue }
            f.last = now; f.run((long, now))
        }
        all.removeAll { $0.it == nil }
    }
}

/// '동작 줄이기'. 앱의 어디서나 이것만 본다.
extension Motion {
    /// 점검에서 정한다. 점검하는 Mac의 설정에 결과가 달라지지 않게 언제나 켜거나 끈다.
    nonisolated(unsafe) static var forced: Bool?
    nonisolated static var still: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
/// SwiftUI 화면에서 쓰는 같은 값. 사용자가 설정을 바꾸면 화면도 따라 바뀐다.
@propertyWrapper
struct Still: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    var wrappedValue: Bool { Motion.forced ?? system }
}
