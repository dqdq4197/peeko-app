@testable import PeekoCore
import AppKit
import SwiftUI

/// 설정의 언어 선택. 실제 설정과 실행 중인 앱은 건드리지 않는다.
@MainActor
enum TongueTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let name = "peeko-tongue-\(getpid())", box = UserDefaults.box(name)
        defer { box.removePersistentDomain(forName: name) }
        var mac = ["ko-KR", "en-KR"], work: String?, news: String?, asked = 0, fail: (() -> Void)?
        func make(_ now: String) -> Tongue { Tongue(box, domain: name, now: now, mac: { mac }, busy: { _ in work }, again: { asked += 1; fail = $0 }, update: { news }) }

        check("앱에 든 말과 이름", Tongue.all.prefix(1) == ["en"] && Set(Tongue.all).isSuperset(of: ["en", "ko"]) && Tongue.name("ko") == "한국어" && Tongue.name("en") == "English", "\(Tongue.all) \(Tongue.all.map(Tongue.name))")
        check("맞는 말이 없으면 영어", Tongue.fit(["it-IT"]) == "en" && Tongue.fit(["ko-KR"]) == "ko" && Tongue.fit(["en-GB", "ko-KR"]) == "en" && Tongue.fit([]) == "en", "\(Tongue.fit(["it-IT"])) \(Tongue.fit([]))")
        let t = make("ko")
        check("고르지 않으면 Mac의 언어", t.pick == nil && t.next == "ko", "\(t.pick ?? "없음") \(t.next)")
        t.choose("ko"); check("같은 말을 고르면 다시 켤 것이 없음", t.pick == "ko" && t.next == t.now, t.next)
        t.choose("en")
        check("고른 말은 macOS가 읽는 자리에 적음", box.stringArray(forKey: "AppleLanguages") == ["en"] && t.next == "en" && make("en").pick == "en", "\(box.stringArray(forKey: "AppleLanguages") ?? [])")
        box.set(["ko-KR"], forKey: Tongue.key); t.refresh()
        check("시스템 설정에서 바꾼 것도 그대로 보임", t.pick == "ko" && t.next == "ko", "\(t.pick ?? "없음")")

        t.choose("en"); work = "녹화"; t.restart(every: 0.02); await SelfTest.until(2000) { t.pending != nil }
        let held = t.pending == "녹화" && asked == 0
        work = nil; await SelfTest.until(2000) { asked == 1 }
        check("하던 일이 끝나야 다시 켬", held && asked == 1 && t.pending == nil && t.leaving, "\(asked)")
        t.restart(); let once = asked == 1
        fail?(); check("다시 켜는 것은 한 번만, 못 켰으면 다시 누를 수 있음", once && !t.leaving, "\(asked)")
        work = "녹화"; t.restart(every: 0.02); t.cancel(); work = nil; await Moment.pass(120)
        let stopped = asked == 1 && t.pending == nil
        work = "녹화"; t.restart(every: 0.02); t.choose(nil); work = nil; await Moment.pass(120)
        check("취소나 되돌리기를 고르면 켜지 않음", stopped && asked == 1 && t.pending == nil && box.persistentDomain(forName: name)?[Tongue.key] == nil, "\(asked)")
        t.choose("en"); news = "새 버전"; t.restart(every: 0.02); await Moment.pass(80)
        check("새 버전이 기다리면 따로 켜지 않음", asked == 1 && t.pending == nil && !t.leaving, "\(asked)"); news = nil
        var job: String? = "저장", said: [String] = [], opened = 0
        func press() -> Bool { Reopen.run(every: 0.02, busy: { job }, tell: { said.append($0) }) { opened += 1 } }
        let at = press(); await Moment.pass(100); let hold = !at && opened == 0 && said == ["저장"]
        let more = press(); await Moment.pass(100); let twice = !more && opened == 0 && said == ["저장", "저장"]
        job = nil; await Moment.pass(200); let after = opened == 1
        check("하던 일이 있으면 끝난 뒤에 한 번만 다시 열고, 없으면 바로 엶", hold && twice && after && press() && opened == 2, "\(hold) \(twice) \(opened) \(said)")
        work = "녹화"; let u = Updates.shared, p = Patience(); var told: [String?] = []
        let first = p.hold(every: 0.02, busy: { work }, told: { told.append($0) }) {}; work = nil
        check("다시 기다리게 했는데 일이 끝났으면 까닭을 지움", first && !p.hold(every: 0.02, busy: { work }, told: { told.append($0) }) {} && told == ["녹화", nil] && u.pending == nil, "\(told)")
        t.choose(nil); mac = ["it-IT"]; t.refresh(); check("Mac의 언어를 바꾸면 따라감", t.pick == nil && t.next == "en", t.next)
        check("안내는 고른 말로", Chore.allCases.allSatisfy { $0.tongue("ko").hasSuffix("다시 켭니다") && $0.tongue("en").hasPrefix("Peeko will reopen") }, Chore.record.tongue("en"))

        // 언어를 바꾸고 다시 켜지면 창이 하나도 없었어도 설정으로 돌아온다.
        defer { Comeback.due = false; Comeback.settings = false; Comeback.active = nil; Comeback.drop() }
        Comeback.settings = true; Comeback.active = false; Comeback.save(); Comeback.settings = false; Comeback.active = nil
        let j = (try? Data(contentsOf: Comeback.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check("다시 켜지면 설정으로 돌아오게 적어 둠", j?["settings"] as? Bool == true, "\(j ?? [:])")
        await Comeback.restore { _ in false }
        check("다른 앱을 쓰고 있었으면 설정을 앞에 띄우지 않음", j?["active"] as? Bool == false && !NSApp.windows.contains { $0.isVisible && $0.title == L("Peeko 설정") } && !FileManager.default.fileExists(atPath: Comeback.file.path), "")

        // 그림: 고르기 전, 고른 뒤, 기다리는 중.
        mac = ["ko-KR"]; t.choose(nil)
        for (n, set) in [("idle", {}), ("picked", { t.choose("en") }), ("wait", { work = Chore.record.tongue("en"); t.restart() })] as [(String, () -> Void)] {
            set()
            for dark in [false, true] {
                let host = NSHostingView(rootView: GeneralSettings(updating: true, tongue: t).defaultAppStorage(box).background(Color(nsColor: .windowBackgroundColor)))
                let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 540, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); host.sizingOptions = []; w.contentView = host; w.orderFrontRegardless()
                await Moment.pass(200)
                if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("tongue-\(n)-\(dark ? "dark" : "light").png")) }
                w.close()
            }
        }
        t.cancel()
    }
}
