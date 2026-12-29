@testable import PeekoCore
import Foundation

/// 설정을 여는 방법마다 쓰고 바로 읽어, 어느 것이 얼어붙는지 나란히 잰다. 원인을 확인하려고 잠시 넣었다.
@MainActor
final class StoreProbe {
    private var on = true, count: [String: (all: Int, bad: Int, first: Int?)] = [:]
    init() {
        let path = (Library.apart ?? FileManager.default.temporaryDirectory).appendingPathComponent("probe-\(getpid())").path
        var kinds: [(String, UserDefaults)] = [("경로로 연 것", UserDefaults(suiteName: path)!), ("메모리 저장소", .box("probe-\(getpid())"))]
        // 이 Mac의 진짜 설정은 건드리지 않는다. 쓰고 버리는 GitHub의 Mac에서만 본다.
        if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil { kinds += [("이름으로 연 것", UserDefaults(suiteName: "peeko.probe.\(getpid())")!), ("앱의 기본 설정", .standard)] }
        for (name, d) in kinds { for n in 0..<8 { Task { await self.watch(name, d, "probe-\(n)") } } }
    }
    private func watch(_ name: String, _ d: UserDefaults, _ key: String) async {
        var i = 0; defer { d.removeObject(forKey: key) }
        while on {
            i += 1; await Moment.pass([0, 100, 300, 600, 1500, 3000].randomElement()! + Int.random(in: 0...200))
            d.set(i, forKey: key); let ok = d.integer(forKey: key) == i
            var c = count[name] ?? (0, 0, nil); c.all += 1; if !ok { c.bad += 1; if c.first == nil { c.first = i } }; count[name] = c
        }
    }
    func end() { on = false; for (k, c) in count.sorted(by: { $0.key < $1.key }) { print("INFO  \(k): \(c.all)번 중 틀림 \(c.bad)번\(c.first.map { ", 처음은 \($0)회째" } ?? "")") } }
}
