@testable import PeekoCore
import Foundation

/// 점검이 도는 내내 설정을 쓰고 바로 읽어, 쓴 값이 읽히지 않는 순간을 적는다.
/// GitHub의 Mac에서만 '쓰고 바로 읽는' 점검이 가끔 실패하는 까닭을 찾으려고 넣었다.
@MainActor
final class StoreProbe {
    private static var suite = ""
    static func now(_ name: String) { suite = name }
    private var on = true, tries = 0, wrong: [String] = []

    init() { for n in 0..<24 { Task { await self.watch(n) } } }
    private func watch(_ n: Int) async {
        let path = "peeko-probe-\(getpid())-\(n)".box, d = UserDefaults(suiteName: path)!
        defer { d.removePersistentDomain(forName: path) }
        var i = 0
        while on {
            i += 1
            d.set(["x": "\(i)"], forKey: "before")
            let rest = [0, 100, 300, 600, 1500, 3000].randomElement()! + Int.random(in: 0...200); await Moment.pass(rest)
            d.removeObject(forKey: "before"); d.set([i], forKey: "list"); d.set(i % 2 == 0, forKey: "flag")
            func now(_ d: UserDefaults) -> String { "지운 것 \(d.object(forKey: "before") == nil ? "없음" : "남음") 목록 \(String(describing: d.array(forKey: "list") as? [Int])) 참거짓 \(String(describing: d.object(forKey: "flag") as? Bool))" }
            let want = "지운 것 없음 목록 \(String(describing: Optional([i]))) 참거짓 \(String(describing: Optional(i % 2 == 0)))", got = now(d); tries += 1
            guard got != want else { continue }
            let other = now(UserDefaults(suiteName: path)!), file = NSDictionary(contentsOfFile: path + ".plist").map { "\($0)".replacingOccurrences(of: "\n", with: " ") } ?? "파일 없음"
            var line = "\(StoreProbe.suite) \(n)번 \(i)회 쉼 \(rest)ms: \(got) / 새로 열면 \(other) / 파일 \(file)"
            for ms in [1, 10, 100, 1000] { await Moment.pass(ms); line += " / \(ms)ms 뒤 \(now(d) == want ? "맞음" : "틀림")" }
            wrong.append(line)
        }
    }
    func end() { on = false; print("INFO  설정을 쓰고 바로 읽기 \(tries)번, 틀림 \(wrong.count)번"); wrong.prefix(20).forEach { print("INFO  \($0)") } }
}
