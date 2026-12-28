@testable import PeekoCore
import AppKit
import SwiftUI

/// 누가 Peeko를 부르는지 알아내는 일과, 처음 보는 프로그램을 허용할지 묻는 일.
@MainActor
enum AgentGateTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        await callers(dir: dir, check: check)
        await gate(dir: dir, check: check)
        await socket(check: check)
    }
    private static func start(_ exe: String, _ args: [String]) -> Process {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try? p.run(); return p
    }

    /// 실제 프로세스를 켜서 알아본다.
    private static func callers(dir: URL, check: (String, Bool, String) -> Void) async {
        let me = AgentCaller.trace(getpid()), here = Running(getpid())
        check("돌고 있는 프로그램 읽기", here?.path == Bundle.main.executablePath && here?.arguments.contains("--self-test") == true && here?.parent == getppid(), "\(here as Any)")

        // 스크립트는 실행기가 아니라 그 파일로 안다. 심부름 도구와 글로 준 코드는 시킨 쪽을 본다.
        let script = dir.appendingPathComponent("가짜 에이전트.sh"), py = dir.appendingPathComponent("agent.pl")
        try? "read -t 20 x < <(/bin/sleep 20)\n".write(to: script, atomically: true, encoding: .utf8); try? "sleep 20;\n".write(to: py, atomically: true, encoding: .utf8)
        let all = [start("/bin/bash", [script.path]), start("/usr/bin/perl", [py.path]), start("/bin/sleep", ["20"]), start("/bin/zsh", ["-fc", "/bin/sleep 20; true"]), start("/usr/bin/perl", ["-e", "sleep 20"]), start("/usr/bin/perl", ["-e", "sleep 20"])]
        for _ in 0..<40 { if all.allSatisfy({ (Running($0.processIdentifier)?.arguments.count ?? 0) > 1 }) { break }; await Moment.pass(50) }
        let who = all.map { AgentCaller.trace($0.processIdentifier) }, real = script.resolvingSymlinksInPath().path
        check("스크립트는 그 파일로 앎", who[0].file == real && who[0].maker == nil && who[0].keeps && who[1].file?.hasSuffix("agent.pl") == true && who[0].key != who[1].key, "\(who[0]), \(who[1])")
        check("심부름 도구는 시킨 프로그램으로 앎", who[2] == me && who[3] == me && me.name != "알 수 없는 프로그램", "\(who[2]), \(who[3]), \(me)")
        check("글로 준 코드는 돌 때만 기억", !who[4].keeps && who[4].key != who[5].key && who[4].maker == nil, "\(who[4])")
        all.forEach { $0.terminate() }

        // Apple이 서명한 앱. 켜지 않고 늘 떠 있는 것을 본다.
        if let f = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) {
            let w = AgentCaller.trace(f.processIdentifier)
            check("서명한 앱은 만든 곳까지 앎", w.maker == "Apple" && w.key == "sign:apple:com.apple.finder" && w.app?.hasSuffix("Finder.app") == true, "\(w)")
        }
        func s(_ a: String...) -> String? { Running.script(in: a, runner: a[0]).map { "\($0.file) \($0.plain)" } }
        let read = [s("node", "/a/cli.js", "-x"), s("node", "--no-warnings", "a.js"), s("node", "-r", "/tmp/x.js", "a.js"), s("node", "--import=x", "a.js"), s("node", "-e", "1"), s("bun", "run", "a.ts"), s("python", "-W", "ignore", "a.py"), s("zsh", "-lc", "ls"), s("node")]
        check("실행기에 준 말 읽기", read == ["/a/cli.js true", "a.js true", "a.js false", "a.js false", nil, "a.ts true", "a.py true", nil, nil], "\(read)")
        let named = ["/x/python3.13", "/x/perl5.34", "/x/node", "/x/node-22", "/x/claude"].map(AgentCaller.base)
        check("실행기의 버전 떼기", named == ["python", "perl", "node", "node", "claude"], "\(named)")
        check("만든 곳의 이름", AgentCaller.maker("Developer ID Application: Anthropic PBC (Q6L2SF6YDW)") == "Anthropic PBC" && AgentCaller.maker("Software Signing") == "Software Signing", "")
    }

    static let claude = AgentCaller(key: "sign:Q6L2SF6YDW:com.anthropic.claude-code", name: "Claude Code", maker: "Anthropic PBC", file: "/Users/me/.local/bin/claude", kind: .claude)
    static let node = AgentCaller(key: "file:/opt/node|/Users/me/.asdf/installs/nodejs/24.1.0/lib/node_modules/@google/gemini-cli/dist/index.js", name: "index.js", file: "/Users/me/.asdf/installs/nodejs/24.1.0/lib/node_modules/@google/gemini-cli/dist/index.js")

    private static func gate(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko.gate.\(getpid())".box, d = UserDefaults(suiteName: suite)!; defer { d.removePersistentDomain(forName: suite) }
        func make() -> (AgentBook, AgentGate) { let b = AgentBook(defaults: d, look: { [] }, copy: { _ in }, open: { _ in false }); return (b, AgentGate(book: b, patience: 2, hidden: true)) }
        var (book, gate) = make()
        func state(_ id: String) -> AgentBook.Row.State? { book.rows.first { $0.id == id }?.state }
        func up(_ on: Bool = true) async { for _ in 0..<60 where (gate.panel != nil) != on { await Moment.pass(16) } }
        func said(_ r: AgentReply?) -> String { r.map { "\($0.body) \($0.result)" } ?? "됨" }

        book.met("claude-code", used: false, who: claude)
        check("인사만으로는 묻지 않음", gate.panel == nil && book.rows.first?.note == "처음 쓸 때 허용할지 묻습니다", "\(book.rows)")

        // 막 뜬 창의 클릭은 받지 않고, 답하면 사라진 다음에 일을 시작한다.
        let one = Task { await gate.check("capture", ["window": "Safari"], "claude-code", claude) }; await up()
        let title = gate.panel?.title ?? "", work = gate.line.first?.work, twin = Task { await gate.check("look", [:], "claude-code", claude) }
        gate.press(true); let early = book.allowed(claude) == nil && gate.panel != nil
        await Moment.pass(600); let lone = gate.line.count == 1
        gate.press(true); let a = await one.value, a2 = await twin.value
        check("처음 일을 시키면 한 번 물음", title == "Claude Code에서 Peeko를 사용하려고 합니다" && work?.hasSuffix("창 찍기") == true && lone && a == nil && a2 == nil && gate.panel == nil, "\(title), \(work ?? ""), \(said(a))")
        check("막 뜬 창의 클릭은 받지 않음", early, "")
        let quick = await gate.check("look", [:], "다른 이름", claude)
        (book, gate) = make(); let later = await gate.check("look", [:], nil, claude)
        check("허용하면 다시 묻지 않음", quick == nil && later == nil && gate.panel == nil && book.rows.count == 1 && { if case .linked(.some) = state("claude") { true } else { false } }(), "\(book.rows)")

        // 이름을 흉내 내도 다른 프로그램이면 따로 묻고, 원래 것의 자리를 빼앗지 못한다.
        var fake = node; fake.key = "file:/tmp/fake"; fake.file = "/tmp/fake"
        let two = Task { await gate.check("capture", [:], "claude-code", fake) }; await up()
        let warn = gate.panel?.title == "확인되지 않은 프로그램에서 Peeko를 사용하려고 합니다"; await Moment.pass(600); gate.press(false); let b = await two.value; await up(false)
        check("이름을 흉내 내도 따로 물음", warn && b?.failed == true && said(b).contains("막았다") && book.allowed(claude) == true && book.allowed(fake) == false && state("claude") != .blocked && book.rows.count == 2, "\(book.rows)")
        let still = await gate.check("capture", [:], "claude-code", fake)
        check("막으면 다시 묻지 않음", still?.failed == true && gate.panel == nil, said(still))

        // 답이 없으면 기다린다고 알리고, 창은 남아 나중에 답할 수 있다.
        let three = Task { await gate.check("record_start", [:], "gemini-cli-mcp-client", node) }; await up()
        await Moment.pass(2200); let c = await three.value, left = gate.panel != nil && book.allowed(node) == nil
        gate.press(true); await up(false); let after = await gate.check("look", [:], nil, node)
        check("답이 늦으면 기다린다고 알림", c?.failed == true && said(c).contains("기다린다") && left && after == nil && gate.panel == nil, said(c))

        // 설정에서 정해도 창이 닫힌다. 여럿이면 차례로 묻는다.
        func other(_ n: Int) -> AgentCaller { AgentCaller(key: "file:/tmp/\(n)", name: "낯선 \(n)", file: "/tmp/\(n)") }
        let queue = (0..<4).map { n in Task { await gate.check("windows", [:], nil, other(n)) } }; for _ in 0..<60 where gate.line.count < 4 { await Moment.pass(16) }
        let full = await gate.check("windows", [:], nil, other(9)), first = gate.line.first?.who
        if let first { book.allow(false, key: first.key) }
        for _ in 0..<60 where gate.line.count != 3 || gate.panel == nil { await Moment.pass(16) }
        let next = gate.line.first?.who; gate.clear(); var out: [Bool] = []; for q in queue { out.append(await q.value?.failed == true) }
        check("설정에서 정해도 되고 차례로 물음", first != nil && next != nil && first != next && out == [true, true, true, true] && gate.panel == nil && gate.line.isEmpty, "\(out)")
        check("창을 끝없이 쌓지 못함", full?.failed == true && said(full).contains("너무 많다"), said(full))
        book.forget("claude"); check("목록에서 지우면 다시 물음", book.allowed(claude) == nil, "")
        // 0.25.0에서 넘어온 줄은 어떤 프로그램인지 모른다. 미리 허용해 두지 못한다.
        d.set(Data(#"[{"id":"codex","title":"Codex"}]"#.utf8), forKey: Pref.agentSeen); (book, gate) = make()
        book.allow(false, id: "codex"); let shut = state("codex") == .blocked; book.allow(true, id: "codex")
        check("모르는 줄은 미리 허용하지 않음", shut && book.seen.first?.allowed == nil, "\(book.seen)")
        // 다시 켜면 돌 때만 기억하는 것은 잊는다.
        var once = node; once.key = AgentCaller.once + "1"; book.met("x", used: false, who: once); book.allow(true, key: once.key)
        check("돌 때만 기억하는 것", book.allowed(once) == true && make().0.allowed(once) == nil, "")

        // 그림: 확인된 것, 아닌 것, 이름이 아주 긴 것.
        var long = node; long.name = "x"
        for (name, ask) in [("sure", AgentGate.Ask(who: claude, said: "claude-code", work: "Safari 창 찍기")), ("unsure", .init(who: node, said: "gemini-cli-mcp-client", work: "전체 화면 찍기")),
                            ("long", .init(who: long, said: String(repeating: "아주 긴 이름 ", count: 6), work: String(repeating: "긴 파일 이름 ", count: 6) + "열기"))] {
            for dark in [false, true] {
                let host = NSHostingView(rootView: AgentGateView(ask: ask, solid: true) { _ in }), size = host.fittingSize
                let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .clear; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host; w.orderFrontRegardless(); await Moment.pass(100)
                if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("gate-\(name)-\(dark ? "dark" : "light").png")) }
                if !dark { check("허용 창 \(name)", size.width == 320 && size.height > 280 && size.height < 430, "\(size)") }
                w.close()
            }
        }
        // 설정 목록: 허용한 것, 아직 묻지 않은 것, 막은 것.
        d.set(true, forKey: Pref.agent); d.removeObject(forKey: Pref.agentSeen); (book, gate) = make()
        book.met("", used: true, who: claude); book.allow(true, key: claude.key)
        book.met("", used: false, who: AgentCaller(key: "sign:2DC432GLL2:codex", name: "Codex", maker: "OpenAI", kind: .codex)); book.met("gemini-cli", used: false, who: node); book.allow(false, key: node.key)
        for dark in [false, true] {
            let host = NSHostingView(rootView: AgentSettings(book: book).defaultAppStorage(d).frame(width: 560, height: 420).background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host; w.orderFrontRegardless(); await Moment.pass(300)
            if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("gate-settings-\(dark ? "dark" : "light").png")) }
            w.close()
        }
        check("설정에서 막은 것과 허용한 것", book.rows.map(\.state).last == .blocked && book.rows.count == 3, "\(book.rows)")
    }

    /// 실제 통로: `Peeko mcp`가 옮긴 말도 그것을 켠 프로그램이 한 것으로 안다.
    private static func socket(check: (String, Bool, String) -> Void) async {
        let path = "/tmp/peeko-gate-\(getpid()).sock", heard = Callers()
        guard let port = AgentPort(path: path, handle: { _, _, _, who in await heard.add(who); return AgentReply(body: [:]) }) else { check("통로 반대편 알아보기", false, "열지 못함"); return }
        let exe = Bundle.main.executablePath ?? ""
        for (tool, args) in [(exe, ["agent", "look"]), ("/bin/zsh", ["-fc", "'\(exe)' agent look; true"]), ("/bin/zsh", ["-fc", "echo '{\"tool\":\"look\"}' | /usr/bin/nc -U -w 2 \(path); true"])] {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = FileHandle.nullDevice
            p.environment = ProcessInfo.processInfo.environment.merging(["PEEKO_SOCKET": path]) { $1 }
            try? p.run(); await Apart.run { p.waitUntilExit() }
        }
        port.stop(); let all = await heard.all, me = AgentCaller.trace(getpid())
        check("통로 반대편 알아보기", all.count == 3 && all.allSatisfy { $0 == me }, "\(all)")
    }
    private actor Callers { var all: [AgentCaller] = []; func add(_ w: AgentCaller) { all.append(w) } }
}
