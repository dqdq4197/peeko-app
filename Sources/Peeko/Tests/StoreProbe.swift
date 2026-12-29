@testable import PeekoCore
import AppKit

/// 점검이 도는 내내 설정을 쓰고 바로 읽어, 쓴 값이 읽히지 않게 되는 순간과 그때의 상태를 적는다.
/// GitHub의 Mac에서만 '쓰고 바로 읽는' 점검이 가끔 실패하는 까닭을 찾으려고 잠시 넣었다.
@MainActor
final class StoreProbe {
    private static var suite = "", passed: [String] = []
    static func now(_ name: String) { suite = name; passed.append("\(name) \(stamp()) 파일 \(files())") }
    private static func stamp() -> String { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f.string(from: Date()) }
    private static func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1 }
    private var on = true, tries = 0, wrong = 0, notes: [String] = [], first: Date?
    private let main = "peeko-probe-\(getpid())".box

    init() { notes.append("시작 \(Self.stamp()) \(Self.daemon())"); for n in 0..<24 { Task { await self.watch(n) } } }
    nonisolated private static func sh(_ c: String) -> String {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", c]; p.standardOutput = o; p.standardError = o
        guard (try? p.run()) != nil else { return "못 돌림" }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
    }
    private static func daemon() -> String { sh("ps -axo pid,user,lstart,ucomm | grep '[c]fprefsd' | tr -s ' ' | tr '\\n' ';'") }
    private func ok(_ d: UserDefaults, _ v: Int) -> Bool { d.set(v, forKey: "n"); return d.integer(forKey: "n") == v }

    private func watch(_ n: Int) async {
        let path = main + "-\(n)", d = UserDefaults(suiteName: path)!
        defer { d.removePersistentDomain(forName: path) }
        var i = 0
        while on {
            i += 1; d.set(i, forKey: "before")
            await Moment.pass([0, 100, 300, 600, 1500, 3000].randomElement()! + Int.random(in: 0...200))
            d.removeObject(forKey: "before"); tries += 1
            guard !ok(d, i) else { continue }
            wrong += 1; if first == nil { first = Date(); look(d, path) }
        }
    }
    /// 처음 틀린 순간 무엇이 되고 무엇이 풀어 주는지.
    private func look(_ d: UserDefaults, _ path: String) {
        var out = ["처음 틀림 \(Self.stamp()) \(Self.suite) 파일 \(Self.files()) 앞에 \(NSApp.isActive) 방식 \(NSApp.activationPolicy().rawValue)", "담당 \(Self.daemon())"]
        var v = 1000; func t(_ s: String, _ x: UserDefaults) { v += 1; out.append("\(s): \(ok(x, v) ? "맞음" : "틀림")") }
        t("같은 것 다시", d); t("새로 연 것", UserDefaults(suiteName: path)!)
        t("처음 여는 경로", UserDefaults(suiteName: main + "-new")!); t("처음 여는 경로 두 번째", UserDefaults(suiteName: main + "-new")!)
        // 이 Mac의 진짜 설정은 건드리지 않는다. 쓰고 버리는 GitHub의 Mac에서만 본다.
        if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil {
        t("처음 여는 이름", UserDefaults(suiteName: "peeko.probe.\(getpid())")!); t("이름 두 번째", UserDefaults(suiteName: "peeko.probe.\(getpid())")!)
        t("기본 설정", .standard); t("기본 두 번째", .standard); UserDefaults.standard.removeObject(forKey: "n"); UserDefaults().removePersistentDomain(forName: "peeko.probe.\(getpid())") }
        d.synchronize(); t("synchronize 뒤", d)
        CFPreferencesAppSynchronize(path as CFString); t("CFPreferencesAppSynchronize 뒤", d)
        t("그 뒤 다시", d)
        let f = FileManager.default, u = URL(fileURLWithPath: path + ".plist"); out.append("파일 \((NSDictionary(contentsOf: u)?["n"]).map { "\($0)" } ?? "없음") 폴더 \(f.fileExists(atPath: u.deletingLastPathComponent().path))")
        notes += out
    }
    func end() async {
        on = false; print("INFO  설정을 쓰고 바로 읽기 \(tries)번, 틀림 \(wrong)번"); notes.forEach { print("INFO  \($0)") }
        guard let first else { print("INFO  끝 \(Self.stamp()) \(Self.daemon())"); return }
        Self.passed.suffix(14).forEach { print("INFO  지난 점검 \($0)") }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; let a = f.string(from: first.addingTimeInterval(-8)), b = f.string(from: first.addingTimeInterval(2)), me = getpid()
        let log = await Apart.run { Self.sh("log show --start '\(a)' --end '\(b)' --info --debug --style compact --predicate 'process == \"cfprefsd\" OR subsystem == \"com.apple.defaults\" OR (processID == \(me) AND (eventMessage CONTAINS[c] \"pref\" OR eventMessage CONTAINS[c] \"shmem\" OR eventMessage CONTAINS[c] \"memory\"))' 2>/dev/null | cut -c1-330 | uniq -c -f 4 | tail -70") }
        log.split(separator: "\n").forEach { print("INFO  기록 \($0)") }
    }
}
