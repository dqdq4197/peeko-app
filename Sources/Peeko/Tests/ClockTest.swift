@testable import PeekoCore
import AppKit

/// 점검용 시계가 약속대로 흐르는지. 움직임을 보는 모든 점검이 이 위에서 돈다.
@MainActor
enum ClockTest {
    static func run(check: (String, Bool, String) -> Void) async {
        // 느린 컴퓨터에서 여럿이 함께 기다려도, 기다린 쪽은 부탁한 만큼만 지난 때에 깨어나야 한다.
        // 그렇지 않으면 0.2초짜리 움직임이 볼 틈도 없이 끝나 버린다.
        var on = true, others = 0
        let crowd = (0..<24).map { _ in Task { while on { await Moment.pass(40); others += 1; usleep(2000) } } }
        await Moment.pass(50); var over: [Double] = []
        for _ in 0..<12 { let t = Moment.now; await Moment.pass(30); over.append((Moment.now - t) * 1000 - 30) }
        on = false; for c in crowd { await c.value }
        check("여럿이 기다려도 부탁한 만큼만 흐름", over.max()! < 2 && over.min()! > -2 && others > 24, String(format: "더 흐른 것 %.0f~%.0fms, 곁에서 %d번", over.min()!, over.max()!, others))

        // 함께 기다리면 먼저 끝날 것부터 깨어나고, 그때 울릴 일은 이미 울린 뒤다.
        var said: [String] = []; Moment.after(0.05) { said.append("일") }
        async let long: Void = { await Moment.pass(120); said.append("긴 것") }()
        async let short: Void = { await Moment.pass(60); said.append("짧은 것") }()
        _ = await (long, short)
        check("먼저 끝날 것부터 차례로", said == ["일", "짧은 것", "긴 것"], "\(said)")

        // 취소하면 끝까지 기다리지 않는다. 이미 취소된 것도 마찬가지다.
        let t = Moment.now, lazy = Task { () -> Bool in do { try await Moment.wait(30); return false } catch { return true } }
        await Moment.pass(40); lazy.cancel(); let quit = await lazy.value, took = Moment.now - t
        let early = Task { () -> Bool in do { try await Moment.wait(30); return false } catch { return true } }; early.cancel(); let none = await early.value
        check("취소하면 바로 끝남", quit && none && took < 1, String(format: "%.2f초", took))

        // 실제 시계보다 빨리 흐르지 않는다.
        let real = CACurrentMediaTime(), app = Moment.now; await Moment.pass(300)
        check("실제보다 빠르지 않음", Moment.now - app <= CACurrentMediaTime() - real + 0.02, "")
    }
}
