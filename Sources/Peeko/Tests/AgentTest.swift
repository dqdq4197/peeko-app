@testable import PeekoCore
import AppKit
import SwiftUI

/// 에이전트가 편집기에 표시를 넣고 고치는 일과, 그 요청이 오가는 길.
@MainActor
enum AgentTest {
    /// 주문 화면처럼 생긴 그림. 실제 화면은 쓰지 않는다.
    static func page(_ w: Int = 1200, _ h: Int = 800) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(CGPath(roundedRect: CGRect(x: 60, y: 60, width: w - 120, height: h - 170), cornerWidth: 18, cornerHeight: 18, transform: nil)); c.fillPath()
        c.setFillColor(CGColor(srgbRed: 0.16, green: 0.42, blue: 0.9, alpha: 1)); c.addPath(CGPath(roundedRect: CGRect(x: 880, y: 110, width: 200, height: 60), cornerWidth: 12, cornerHeight: 12, transform: nil)); c.fillPath()
        func put(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ white: Bool = false) {
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: white ? NSColor.white : NSColor(white: 0.15, alpha: 1)]))
            c.textPosition = CGPoint(x: x, y: y); CTLineDraw(l, c)
        }
        put("주문 확인", 60, 720, 38); put("받는 사람", 110, 560, 26); put("김하늘", 380, 560, 26); put("이메일", 110, 480, 26); put("haneul@example.com", 380, 480, 26)
        put("쿠폰 적용", 110, 400, 26); put("변경", 980, 560, 24); put("변경", 980, 480, 24); put("결제하기", 930, 130, 26, true)
        return c.makeImage()!
    }
    /// 이름 바로 아래에 때가 적힌 목록. 왼쪽에는 아이콘, 오른쪽에는 차례가 있어 말풍선을 놓을 곳이 마땅치 않다.
    static func tightPage() -> CGImage {
        let c = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        for (s, y, size) in [("여객선 도착", 550, 28), ("오전 9:30", 510, 23), ("언덕 숙소", 400, 28), ("오전 10:50", 360, 23), ("들꽃 공원", 250, 28), ("오후 12:20", 210, 23)] as [(String, CGFloat, CGFloat)] {
            c.textPosition = CGPoint(x: 170, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(white: 0.15, alpha: 1)])), c)
        }
        for y in [505, 355, 205] as [CGFloat] {
            c.setFillColor(CGColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1)); c.addPath(CGPath(roundedRect: CGRect(x: 52, y: y, width: 92, height: 92), cornerWidth: 22, cornerHeight: 22, transform: nil)); c.fillPath()
            c.setFillColor(CGColor(gray: 0.9, alpha: 1)); c.fillEllipse(in: CGRect(x: 576, y: y + 20, width: 52, height: 52))
        }
        return c.makeImage()!
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        await AgentFilmTest.run(dir: dir, check: check)
        var mine = RecordOptions(); mine.microphone = ""; mine.camera = ""; mine.keys = .all; mine.gif = true; mine.systemAudio = true; mine.dim = true
        let o = Agent.options(mine, sound: false)
        check("에이전트의 녹화는 마이크, 카메라, 키 입력을 담지 않음", o.microphone == nil && o.camera == nil && o.keys == .off && !o.gif && !o.systemAudio && o.countdown == 3 && o.dim, "")
        let f = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 95, y: 0, width: 100, height: 100), CGRect(x: 50, y: 50, width: 100, height: 100)]
        check("녹화할 창을 가린 창을 알아챔", Agent.cover(0, f) == nil && Agent.cover(1, f) == nil && Agent.cover(2, f) == 0, "")
        func shown(_ id: CGWindowID, _ app: String, _ pid: pid_t, _ x: Double) -> Agent.Shown { .init(id: id, app: app, title: "", size: CGSize(width: 100, height: 100), frame: CGRect(x: x, y: 0, width: 100, height: 100), pid: pid) }
        let stage = CGRect(x: 0, y: 0, width: 100, height: 100), piled = [shown(1, "메모", 7, 40), shown(2, "가게", 8, 20), shown(3, "Peeko", 9, 0), shown(4, "먼 창", 6, 300), shown(5, "가게", 8, 0), shown(6, "뒤 창", 5, 0)]
        let veil = Agent.veiled(5, stage, piled, me: 9)
        check("녹화하는 동안 위를 가린 다른 앱의 창을 알아챔", veil == ["메모"] && Agent.veiled(99, stage, piled, me: 9).isEmpty, "\(veil)")
        check("함께 찍힌 것이 있을 때만 알림", Agent.caution([], []) == nil && Agent.caution([], veil)?.contains("메모") == true && Agent.caution(["SecurityAgent"], []) == Agent.warning, "")
        func w(_ o: String, _ x: Double) -> [String: Any] { [kCGWindowOwnerName as String: o, kCGWindowBounds as String: ["X": x, "Y": 100, "Width": 260, "Height": 300] as NSDictionary] }
        let zone = CGRect(x: 0, y: 500, width: 600, height: 400)
        check("녹화하는 곳에 뜬 macOS의 확인 창을 알아챔", Agent.asked(zone, [w("Safari", 100), w("UserNotificationCenter", 100), w("SecurityAgent", 900)], top: 1000) == ["UserNotificationCenter"], "")
        let stop = await Agent.handle("record_stop", [:]), long = await Agent.handle("record_start", ["limit": 9999]); check("시작하지 않은 녹화는 멈출 수 없고 너무 길게도 못 함", stop.failed && long.failed && Recorder.current == nil, "\(stop.body) \(long.body)")
        let e = Editor(image: page(), scale: 1), desk = AgentDesk(editor: e)
        func save(_ r: AgentReply, _ n: String) { try? r.image?.write(to: dir.appendingPathComponent("agent-\(n).png")) }
        func ids(_ r: AgentReply) -> [String] { (r.body["added"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
        let seen = await desk.look(), texts = seen.body["text"] as? [[String: Any]] ?? []
        let pay = texts.first { ($0["text"] as? String)?.contains("결제하기") == true }?["box"] as? [Int] ?? []
        check("화면 속 글자와 자리를 알려 줌", pay.count == 4 && abs(pay[0] - 930) < 12 && pay[1] > 630 && pay[1] < 672, "\(pay), \(texts.count)줄")

        let r = await desk.annotate([["kind": "number", "target": "받는 사람"], ["kind": "number", "target": "쿠폰 적용"], ["kind": "arrow", "target": "결제하기", "text": "마지막으로 누르기"],
                                     ["kind": "box", "target": "변경", "nth": 2], ["kind": "text", "target": "김하늘", "text": "이름을 확인하세요"]], pace: 0)
        save(r, "marks")
        let m = e.drawing.marks, button = CGRect(x: 880, y: 110, width: 200, height: 60), whole = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let arrow = m.first { $0.tool == .arrow }, box = m.first { $0.tool == .rect }, lines = await desk.words()
        check("글자로 가리킨 곳에 놓음", !r.failed && m.count == 6 && m.filter { $0.tool == .counter }.map(\.number) == [1, 2] && arrow.map { button.insetBy(dx: -40, dy: -40).contains($0.end) } == true && box.map { abs($0.rect.midY - 489) < 14 && $0.rect.midX > 960 } == true, "\(m.count)개, \(r.body["error"] ?? "")")
        let apart = m.filter { $0.tool == .text || $0.tool == .counter }.map { $0.tool == .text ? $0.textBox : $0.bounds }
        check("그림 안에 놓고 글자를 가리지 않음", apart.allSatisfy { b in whole.contains(b) && !lines.contains { let i = $0.box.intersection(b); return !i.isNull && i.width * i.height > $0.box.width * $0.box.height * 0.1 } }, "\(apart.map(\.integral))")
        check("말풍선 꼬리가 그 글자를 가리킴", m.contains { $0.tool == .text && $0.hasTail && CGRect(x: 370, y: 550, width: 110, height: 45).insetBy(dx: -10, dy: -10).contains($0.tip) }, "")
        e.undo(); let undone = e.drawing.marks.isEmpty; e.redo()
        check("한 번에 취소하고 되살림", undone && e.drawing.marks == m, "")

        // 바로 아래에 다른 글이 붙어 있으면, 말풍선의 꼬리도 그 글을 지나지 않는 쪽에 놓는다.
        let tight = Editor(image: tightPage(), scale: 2), td = AgentDesk(editor: tight), tr = await td.annotate([["kind": "number", "target": "언덕 숙소"], ["kind": "text", "target": "언덕 숙소", "text": "누르면 지도에서 보여요"]], pace: 0); save(tr, "tail")
        let under = await td.words().first { $0.words.map(\.0).joined().contains("10:50") }?.box, tm = tight.drawing.marks.last
        let crossed = under.flatMap { u in tm.map { m in (0...40).contains { let t = CGFloat($0) / 40; return u.insetBy(dx: -10, dy: -3).contains(CGPoint(x: m.tip.x + (min(m.textBox.maxX, max(m.textBox.minX, m.tip.x)) - m.tip.x) * t, y: m.tip.y + (min(m.textBox.maxY, max(m.textBox.minY, m.tip.y)) - m.tip.y) * t)) } } }
        check("말풍선 꼬리가 다른 글을 가리지 않음", !tr.failed && crossed == false && tm.map { m in !m.textBox.intersects(under!) } == true, "\(String(describing: tm?.textBox)) \(String(describing: under))")

        // 고치기와 지우기
        let list = ids(r), first = list.first ?? "", was = e.drawing.marks[0].start
        let fix = await desk.annotate([["id": first, "at": [600, 90], "color": "#2266EE"], ["id": list.last ?? "", "remove": true]], pace: 0), moved = e.drawing.marks[0]
        check("id로 옮기고 색을 바꾸고 지움", !fix.failed && moved.start != was && abs(moved.start.x - 600) < 1 && abs(moved.start.y - 710) < 1 && (moved.color.components?[2] ?? 0) > 0.9 && e.drawing.marks.count == 5, "\(moved.start)")
        let held = e.drawing, bad = await desk.annotate([["kind": "box", "target": "쿠폰"], ["kind": "box", "target": "변경"]], pace: 0), lost = await desk.annotate([["kind": "arrow", "target": "없는 글자"]], pace: 0)
        let odd = await desk.annotate([["kind": "box", "box": [1, 2]]], pace: 0), far = await desk.annotate([["kind": "box", "box": [5000, 10, 20, 20]]], pace: 0)
        check("잘못된 요청은 이유를 알리고 아무것도 바꾸지 않음", bad.failed && lost.failed && odd.failed && far.failed && e.drawing == held && "\(bad.body)".contains("2곳"), "\(bad.body["error"] ?? "")")

        // 넣는 동안 사람이 취소하면 멈춘다.
        e.drawing = Drawing(); async let slow = desk.annotate((0..<5).map { ["kind": "number", "at": [100 + $0 * 60, 700]] }, pace: 0.12)
        for _ in 0..<400 where e.drawing.marks.isEmpty { await Moment.pass(20) }
        e.undo(); let cut = await slow
        check("넣는 동안 취소하면 멈춤", e.drawing.marks.isEmpty && cut.body["note"] != nil, "\(e.drawing.marks.count)")

        // 사람이 넣은 펜과 새 글 모양도 보여 주고, 글자를 바꿔도 모양은 그대로 둔다.
        e.drawing = Drawing()
        var pen = Mark(tool: .pen, start: CGPoint(x: 200, y: 200), end: CGPoint(x: 400, y: 240), color: CGColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1), width: 6); pen.points = (0...20).map { CGPoint(x: 200 + $0 * 10, y: 200 + $0 * 2) }; pen.weights = pen.points.map { _ in 1 }; pen.style = 1
        func words(_ style: Int, _ s: String, _ p: CGPoint, wrap: CGFloat = 0) -> Mark { var m = Mark(tool: .text, start: p, end: p, color: pen.color, width: 5); m.style = style; m.text = s; m.wrap = wrap; m.align = 1; m.font = 3; return m }
        let hand = [pen] + [3, 4, 5].enumerated().map { words($1, $1 == 5 ? "⌘ S" : "손으로 쓴 글", CGPoint(x: 560, y: 680 - $0 * 90), wrap: $1 == 4 ? 200 : 0) }
        e.drawing.marks = hand
        let mixed = await desk.look(); save(mixed, "styles")
        let kinds = (mixed.body["marks"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }, blank = AgentDesk(editor: Editor(image: page(), scale: 1)).picture()
        let put = await desk.annotate([["kind": "number", "target": "쿠폰 적용"], ["id": AgentDesk.name(hand[2]), "text": "바꾼 글"]], pace: 0), new = e.drawing.marks; save(put, "styles-put")
        check("펜과 새 글 모양을 보고 모양을 지키며 고침", kinds == ["pen", "text", "text", "text"] && mixed.image != blank && !put.failed && new.count == 5 && new[0] == hand[0] && new[2].text == "바꾼 글" && [new[2].style, new[2].font, new[2].align] == [4, 3, 1] && new[2].wrap == 200 && new[4].tool == .counter, "\(kinds) \(put.body["error"] ?? "")")
        e.drawing = Drawing()

        // 가린 글은 돌려주지 않는다.
        let hid = await desk.hide(), after = await desk.look(); save(after, "hidden")
        check("개인정보를 덮고 내용은 돌려주지 않음", e.drawing.marks.count == 1 && !"\(hid.body) \(after.body)".contains("haneul"), "\(hid.body)")

        // 큰 그림은 줄여 보내고 좌표도 그 그림에 맞는다. 자른 뒤에도 같다.
        let big = Editor(image: page(4000, 800), scale: 2), d = AgentDesk(editor: big); big.drawing.crop = CGRect(x: 40, y: 40, width: 3600, height: 720)
        let l = await d.look(), size = l.body["size"] as? [Int] ?? [], pic = l.image.flatMap { NSBitmapImageRep(data: $0) }
        let there = CGRect(x: 880, y: 110, width: 200, height: 60), back = d.rect(d.seen(there).map(Double.init))
        check("줄이고 자른 그림의 좌표", size == [1568, 314] && pic?.pixelsWide == 1568 && abs(back.midX - there.midX) < 4 && abs(back.midY - there.midY) < 4, "\(size), \(back)")

        // 오가는 길: 실제 소켓으로 MCP 요청을 주고받는다.
        let path = "/tmp/peeko-\(getpid()).sock"
        guard let port = AgentPort(path: path, handle: { t, a, _, _ in await MainActor.run { AgentReply(body: ["tool": t, "n": a["n"] ?? 0]) } }) else { check("에이전트 통로", false, "열지 못함"); return }
        func ask(_ s: String) async -> [String: Any] { await Apart.run { AgentRelay.answer(s, path: path) }.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:] }
        let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
        let hello = await ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#), tools = await ask(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)
        let call = await ask(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"look","arguments":{"n":7}}}"#), none = await ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#), wrong = await ask(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm"}}"#)
        check("MCP로 묻고 답함", (hello["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18" && ((tools["result"] as? [String: Any])?["tools"] as? [Any])?.count == AgentTools.list.count && "\(call)".contains("look") && none.isEmpty && wrong["error"] != nil, "")
        // 2026-07-28 규격: 인사 없이 요청마다 버전을 적는다.
        func fresh(_ method: String, _ more: String = "", version: String = AgentRelay.latest) async -> [String: Any] {
            await ask(#"{"jsonrpc":"2.0","id":9,"method":"\#(method)","params":{\#(more)"_meta":{"io.modelcontextprotocol/protocolVersion":"\#(version)","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        }
        func result(_ o: [String: Any]) -> [String: Any] { o["result"] as? [String: Any] ?? [:] }
        func code(_ o: [String: Any]) -> Int { (o["error"] as? [String: Any])?["code"] as? Int ?? 0 }
        let found = result(await fresh("server/discover")), menu = result(await fresh("tools/list")), did = result(await fresh("tools/call", #""name":"look","arguments":{"n":7},"#))
        check("인사 없는 새 MCP로도 묻고 답함", found["supportedVersions"] as? [String] == [AgentRelay.latest] && (found["capabilities"] as? [String: Any])?["tools"] != nil && [found, menu, did].allSatisfy { $0["resultType"] as? String == "complete" && $0["_meta"] != nil }
              && [found, menu].allSatisfy { $0["ttlMs"] is Int && $0["cacheScope"] as? String == "public" } && (menu["tools"] as? [Any])?.count == AgentTools.list.count && "\(did)".contains("look"), "")
        let old = await fresh("tools/list", version: "1900-01-01"), bare = await ask(#"{"jsonrpc":"2.0","id":9,"method":"server/discover"}"#), gone = await fresh("ping"), newer = await ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        check("모르는 버전에는 아는 버전을 알려 줌", code(old) == -32022 && "\(old)".contains(AgentRelay.latest) && code(bare) == -32602 && code(gone) == -32601 && result(newer)["protocolVersion"] as? String == "2025-11-25" && result(hello)["resultType"] == nil, "\(code(old)) \(code(bare)) \(code(gone))")
        check("나만 쓸 수 있고 둘이 함께 열리지 않음", mode == 0o600 && AgentPort(path: path, handle: { _, _, _, _ in .fail("") }) == nil, String(mode, radix: 8))
        port.stop(); let off = await ask(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"look"}}"#)
        check("꺼져 있으면 켜는 방법을 알려 줌", (((off["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String ?? "").contains("설정") && !FileManager.default.fileExists(atPath: path), "")
        await links(dir: dir, check: check)
    }

    /// 어떤 에이전트가 있고 연결되었는지와 그것을 보여 주는 설정 화면. 실제 설정, 클립보드, 다른 앱은 건드리지 않는다.
    static func links(dir: URL, check: (String, Bool, String) -> Void) async {
        let exe = "/Applications/내 앱/Pee'ko.app/Contents/MacOS/Peeko"
        func sh(_ k: AgentKind) async -> [String] {
            guard case .paste(let s) = k.way(exe) else { return [] }
            // 셸이 읽은 그대로의 낱말로 되돌려 본다.
            return await Apart.run {
                let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-fc", "printf '%s\\n' " + s]; p.standardOutput = o
                try? p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
            }
        }
        let c = await sh(.claude), x = await sh(.codex), g = await sh(.gemini)
        check("에이전트마다 맞는 명령", c == ["claude", "mcp", "add", "--scope", "user", "peeko", "--", exe, "mcp"] && x == ["codex", "mcp", "add", "peeko", "--", exe, "mcp"] && g == ["gemini", "mcp", "add", "--scope", "user", "peeko", exe, "mcp"], "\(c) \(x) \(g)")
        func opened(_ k: AgentKind) -> URL? { if case .open(let u) = k.way(exe) { u } else { nil } }
        func object(_ d: Data?) -> [String: Any] { d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
        let cursor = opened(.cursor).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }, conf = object(cursor?.queryItems?.first { $0.name == "config" }?.value.flatMap { Data(base64Encoded: $0) })
        let code = opened(.code)?.absoluteString ?? "", put = object(code.components(separatedBy: "install?").last?.removingPercentEncoding.map { Data($0.utf8) })
        check("앱을 여는 주소", cursor?.scheme == "cursor" && conf["command"] as? String == exe && conf["args"] as? [String] == ["mcp"] && code.hasPrefix("vscode:mcp/install?") && put["name"] as? String == "peeko" && put["command"] as? String == exe, code)
        let names = ["claude-code", "codex-mcp-client", "gemini-cli-mcp-client", "Cursor", "cursor-vscode", "Visual Studio Code", "claude-ai", "zed"].map { AgentKind.named($0) }
        check("이름으로 에이전트 알아보기", names == [.claude, .codex, .gemini, .cursor, .cursor, .code, nil, nil], "\(names)")

        let suite = "peeko-agents-\(getpid())", d = UserDefaults(suiteName: suite)!; defer { d.removePersistentDomain(forName: suite) }
        var has: [AgentKind] = [], pasted: [String] = [], went: [URL] = [], can = true
        func make() -> AgentBook { AgentBook(defaults: d, exe: exe, look: { has }, copy: { pasted.append($0) }, open: { went.append($0); return can }) }
        func state(_ b: AgentBook, _ id: String) -> AgentBook.Row.State? { b.rows.first { $0.id == id }?.state }
        let b = make(); b.refresh(); let none = b.rows.isEmpty && b.rest == AgentKind.allCases
        has = [.claude, .codex]; b.refresh()
        check("있는 에이전트가 바로 보임", none && b.rows.map(\.id) == ["claude", "codex"] && b.rows.allSatisfy { $0.state == .idle } && b.rest == [.gemini, .cursor, .code], "\(b.rows)")
        b.connect("codex"); let asked = b.copied == "codex" && pasted.count == 1 && b.rows.map(\.id) == ["claude", "codex"]; await Moment.pass(1800); let calm = b.copied == nil
        b.connect("cursor"); let away = went.count == 1 && pasted.count == 1; can = false; b.connect("code")
        var lost = false; if case .asked(let n)? = state(b, "code") { lost = n.contains("찾지 못했습니다") }
        check("연결을 누르면 복사하거나 그 앱을 엶", asked && calm && away && lost, "\(asked) \(calm) \(away) \(lost)")
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        b.met("codex-mcp-client", used: false, at: t); let greeted = state(b, "codex") == .linked(nil)
        b.met("codex-mcp-client", used: true, at: t)
        check("연결되면 안내가 사라짐", greeted && state(b, "codex") == .linked(t) && b.asked["codex"] == nil, "\(b.rows)")
        // 예전에 이미 연결해 둔 것: 누르지 않아도 인사하는 순간 연결됨으로 바뀌고, 다시 켜도 기억한다.
        b.met("claude-code", used: false, at: t); let again = make(); again.refresh()
        check("이미 연결해 둔 것도 알아보고 기억함", state(b, "claude") == .linked(nil) && state(again, "claude") == .linked(nil) && state(again, "codex") == .linked(t) && again.linked, "\(again.rows)")
        let count = again.rows.count; again.met("mcp-test-client", used: false, at: t)
        check("연결만 확인하는 인사는 에이전트로 세지 않음", again.rows.count == count, "\(again.rows)")
        again.connect(AgentBook.other); let waits = state(again, AgentBook.other) != nil && pasted.last?.contains("mcpServers") == true
        again.met("Zed\n\u{202E}편집기", used: true, at: t); let mine = again.rows.last
        for i in 0..<20 { again.met("낯선 \(i)", used: true, at: t + Double(i + 10)) }
        check("모르는 에이전트도 이름으로 보임", waits && mine?.title == "Zed편집기" && again.asked[AgentBook.other] == nil && again.rows.count <= 9, "\(mine?.title ?? "") \(again.rows.count)")
        again.forget("claude"); check("목록에서 지우기", state(again, "claude") == .idle && state(make(), "claude") == nil, "")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let noon = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
        let said = [nil, 5, 300, 7200, 86400, 864000].map { (s: Double?) in AgentBook.when(s.map { noon - $0 }, now: noon, calendar: cal) }
        check("마지막으로 쓴 때", said == ["연결됨", "방금 사용", "5분 전 사용", "2시간 전 사용", "어제 사용", "12월 18일 사용"], "\(said)")

        // 실제 소켓: 인사와 도구에 에이전트의 이름이 함께 간다.
        let path = "/tmp/peeko-who-\(getpid()).sock", heard = Heard()
        if let port = AgentPort(path: path, handle: { tool, _, from, _ in await heard.add("\(tool):\(from ?? "-")"); return AgentReply(body: [:]) }) {
            let v = AgentRelay.latest
            for s in [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code","version":"1"}}}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"look"}}"#,
                      #"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"\#(v)","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"codex","version":"1"}}}}"#] { _ = await Apart.run { AgentRelay.answer(s, path: path) } }
            port.stop(); let all = await heard.all
            check("누가 연결했는지 앱에 알림", all == ["hello:claude-code", "look:claude-code", "hello:codex"], "\(all)")
        } else { check("누가 연결했는지 앱에 알림", false, "열지 못함") }

        // 연결을 먼저 하고 허용을 나중에 켠 것: 켜져 있던 에이전트가 아무 일도 하지 않아도 나타난다.
        let late = Heard(), mcp = Process(), input = Pipe(), output = Pipe()
        mcp.executableURL = Bundle.main.executableURL; mcp.arguments = ["mcp"]; mcp.standardInput = input; mcp.standardOutput = output
        mcp.environment = ProcessInfo.processInfo.environment.merging(["PEEKO_SOCKET": path]) { $1 }
        try? mcp.run()
        input.fileHandleForWriting.write(Data((#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code","version":"1"}}}"# + "\n").utf8))
        let greetedOff = await Apart.run { output.fileHandleForReading.availableData.count } > 0
        let open = AgentPort(path: path, handle: { tool, _, from, _ in await late.add("\(tool):\(from ?? "-")"); return AgentReply(body: [:]) })
        for _ in 0..<50 { if await !late.all.isEmpty { break }; await Moment.pass(100) }
        let came = await late.all; open?.stop(); try? input.fileHandleForWriting.close(); await Apart.run { mcp.waitUntilExit() }
        check("먼저 연결하고 나중에 허용해도 나타남", greetedOff && came == ["hello:claude-code"] && mcp.terminationStatus == 0, "\(came)")

        // 안내 그림: 순서마다 한 장.
        for k in [AgentKind.claude, .cursor, nil] {
            let row = HStack(spacing: 0) { ForEach([1.2, 3.1, 4.2, 6.5], id: \.self) { AgentGuide(kind: k, at: $0) } }.background(Color(nsColor: .windowBackgroundColor))
            for dark in [false, true] {
                let host = NSHostingView(rootView: row); host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); host.frame = CGRect(origin: .zero, size: host.fittingSize)
                let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.appearance = host.appearance; w.contentView = host; w.orderFrontRegardless(); await Moment.pass(100)
                if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("guide-\(k?.rawValue ?? "other")-\(dark ? "dark" : "light").png")) }
                if !dark { check("연결 안내 \(k?.title ?? "그 밖")", host.fittingSize.width == 1216 && host.fittingSize.height < 270, "\(host.fittingSize)") }
                w.close()
            }
        }

        // 화면: 없을 때, 찾았을 때, 누른 뒤, 연결된 뒤.
        d.set(true, forKey: Pref.agent)
        for (name, go) in [("none", { _ in has = [] }), ("found", { _ in has = [.claude, .cursor] }), ("asked", { $0.connect("claude") }), ("linked", { $0.met("claude-code", used: true) })] as [(String, (AgentBook) -> Void)] {
            for dark in [false, true] {
                d.removeObject(forKey: Pref.agentSeen); let book = make(); has = [.claude, .cursor]; if name == "none" { go(book) }
                let host = NSHostingView(rootView: AgentSettings(book: book).defaultAppStorage(d).frame(width: 560, height: 420).background(Color(nsColor: .windowBackgroundColor)))
                let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host; w.orderFrontRegardless(); await Moment.pass(200)
                if name != "none" { go(book); await Moment.pass(1000) }
                if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("agents-\(name)-\(dark ? "dark" : "light").png")) }
                if !dark { check("에이전트 설정 화면 \(name)", book.rows.count == (name == "none" ? 0 : 2), "\(book.rows)") }
                w.close()
            }
        }
    }
    private actor Heard { var all: [String] = []; func add(_ s: String) { all.append(s) } }
}
