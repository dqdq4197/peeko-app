import AppKit

/// 켜 둔 Peeko가 에이전트의 요청을 받는 곳. 사용자가 설정에서 켰을 때만 열린다.
@MainActor
enum Agent {
    private static var port: AgentPort?, last: Task<AgentReply, Never>?
    static var on: Bool { UserDefaults.standard.bool(forKey: Pref.agent) }
    static func sync() {
        if on, port == nil { port = AgentPort { tool, args, from, who in
            // 인사는 앞의 일을 기다리지 않고, 허용도 묻지 않는다.
            if tool == AgentPort.hello { await AgentBook.shared.met(from ?? "", used: false, who: who); return AgentReply(body: [:]) }
            if let no = await AgentGate.shared.check(tool, args, from, who) { return no }
            return await Agent.handle(tool, args)
        } } else if !on { port?.stop(); port = nil; AgentGate.shared.clear() }
    }
    /// 요청은 온 차례대로 하나씩 한다.
    static func handle(_ tool: String, _ args: [String: Any]) async -> AgentReply {
        let before = last, t = Task { _ = await before?.value; return await run(tool, args) }
        last = t
        return await t.value
    }
    private static func run(_ tool: String, _ args: [String: Any]) async -> AgentReply {
        do {
            switch tool {
            case "windows": return try await windows()
            case "capture": return try await capture(args["window"] as? String)
            case "open":
                guard let p = args["path"] as? String, p.hasPrefix("/") else { return .fail("path는 전체 경로로 적는다") }
                let u = URL(fileURLWithPath: p)
                guard FileManager.default.fileExists(atPath: p) else { return .fail("파일이 없다: \(p)") }
                if MovieEditor.canOpen(u) { return try await film(u) }
                // 이어서 편집할 동영상 파일은 보관함에 꺼내 연다.
                if FilmPack.isFilm(u) { return try await film(try await Task.detached { try FilmPack.open(u) }.value) }
                return try await show(u)
            case "look": let w = try pick(args); w.settle(); return await named(w, w.desk.look())
            case "annotate": let w = try pick(args); w.settle(); return await named(w, w.desk.annotate(args["marks"] as? [[String: Any]] ?? [], pace: Motion.still ? 0 : 0.14))
            case "hide_private": let w = try pick(args); w.settle(); return await named(w, w.desk.hide())
            case "record_start": return try await record(args)
            case "record_stop": return try await endRecord()
            case "watch": let e = try film(args); return named(e, await FilmDesk(model: e.model).watch((args["times"] as? [NSNumber])?.map(\.doubleValue), result: args["result"] as? Bool == true))
            case "edit_video": let e = try film(args); return named(e, await FilmDesk(model: e.model).edit(args["edits"] as? [[String: Any]] ?? []))
            case "subtitles": let e = try film(args); return named(e, await FilmDesk(model: e.model).subtitle(again: args["again"] as? Bool == true))
            case "export":
                let d = args["document"] as? String ?? "", path = args["path"] as? String
                // 이름표가 없으면 이미지와 동영상 가운데 더 앞에 있는 창을 고른다.
                let movie = d.isEmpty ? MovieEditor.front.first.map { m in AnnotateWindow.front.first.map { m.depth < $0.depth } ?? true } ?? false : d.hasPrefix("v")
                return movie ? try await export(film(args), path) : try export(pick(args), path)
            default: return .fail("없는 도구다: \(tool)")
            }
        } catch { return .fail((error as? AgentDesk.Problem)?.text ?? error.localizedDescription) }
    }
    private static func named(_ w: AnnotateWindow, _ r: AgentReply) -> AgentReply {
        var r = r; if !r.failed { r.body["document"] = w.tag; r.body["title"] = w.title }; return r
    }
    private static func named(_ e: MovieEditor, _ r: AgentReply) -> AgentReply {
        var r = r; if !r.failed { r.body["document"] = e.tag; r.body["title"] = e.title }; return r
    }
    private static func film(_ args: [String: Any]) throws -> MovieEditor {
        let all = MovieEditor.front
        if let d = args["document"] as? String, !d.isEmpty {
            guard let e = all.first(where: { $0.tag == d }) else { throw AgentDesk.Problem(text: "'\(d)' 동영상 편집기 창이 없다. 열린 것: \(all.map { "\($0.tag) \($0.title)" }.joined(separator: ", "))") }
            return e
        }
        guard let e = all.first else { throw AgentDesk.Problem(text: "열린 동영상 편집기가 없다. open으로 동영상을 먼저 연다") }
        return e
    }
    private static func film(_ u: URL) async throws -> AgentReply {
        MovieEditor.open(u)
        for _ in 0..<600 where MovieEditor.open[u] == nil { try? await Moment.wait(0.05) }
        guard let e = MovieEditor.open[u] else { throw AgentDesk.Problem(text: "동영상을 열 수 없다") }
        return named(e, await FilmDesk(model: e.model).watch(nil, result: false))
    }
    private static func export(_ e: MovieEditor, _ path: String?) async throws -> AgentReply {
        if let path, !path.hasPrefix("/") || !["mov", "mp4"].contains((path as NSString).pathExtension.lowercased()) { throw AgentDesk.Problem(text: "동영상을 저장할 path는 .mov로 끝나는 전체 경로다") }
        if let busy = FilmDesk(model: e.model).busy { throw AgentDesk.Problem(text: busy) }
        let u = try await e.model.deliver()
        guard let path else { return named(e, AgentReply(body: ["path": u.path])) }
        // 담긴 형식과 이름이 어긋나지 않게 확장자는 만든 파일을 따른다.
        let to = Library.unique(URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension(u.pathExtension))
        try FileManager.default.copyItem(at: u, to: to)
        return named(e, AgentReply(body: ["path": to.path]))
    }
    private static func pick(_ args: [String: Any]) throws -> AnnotateWindow {
        let all = AnnotateWindow.front
        if let d = args["document"] as? String, !d.isEmpty {
            guard let w = all.first(where: { $0.tag == d }) else { throw AgentDesk.Problem(text: "'\(d)' 편집기 창이 없다. 열린 것: \(all.map { "\($0.tag) \($0.title)" }.joined(separator: ", "))") }
            return w
        }
        guard let w = all.first else { throw AgentDesk.Problem(text: "열린 이미지 편집기가 없다. capture나 open을 먼저 쓴다. 동영상은 watch와 edit_video로 다룬다") }
        return w
    }
    private static func show(_ u: URL) async throws -> AgentReply {
        let had = Set(AnnotateWindow.front.map(\.tag))
        guard AnnotateWindow.open(u), let w = AnnotateWindow.front.first(where: { !had.contains($0.tag) }) else { throw AgentDesk.Problem(text: "이미지를 열 수 없다") }
        return await named(w, w.desk.look())
    }

    // MARK: 캡처

    struct Shown { let id: CGWindowID, app: String, title: String, size: CGSize, frame: CGRect, pid: pid_t }
    private static func list() throws -> [Shown] {
        guard CGPreflightScreenCaptureAccess() else { throw AgentDesk.Problem(text: "Peeko에 화면 기록 권한이 없다. 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 켜 달라고 사용자에게 부탁한다") }
        let names = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).reduce(into: [CGWindowID: (String, String, pid_t)]()) {
            if let id = $1[kCGWindowNumber as String] as? CGWindowID { $0[id] = ($1[kCGWindowOwnerName as String] as? String ?? "", $1[kCGWindowName as String] as? String ?? "", $1[kCGWindowOwnerPID as String] as? pid_t ?? 0) }
        }
        return Capture.windowsFrontToBack().map { Shown(id: $0.id, app: names[$0.id]?.0 ?? "", title: names[$0.id]?.1 ?? "", size: $0.frame.size, frame: $0.frame, pid: names[$0.id]?.2 ?? 0) }
    }
    private static func windows() async throws -> AgentReply {
        AgentReply(body: ["windows": try list().map { ["id": "\($0.id)", "app": $0.app, "title": $0.title, "size": [Int($0.size.width), Int($0.size.height)]] as [String: Any] }])
    }
    private static func find(_ want: String, _ all: [Shown]) throws -> Shown {
        func has(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(want) }
        guard let w = all.first(where: { "\($0.id)" == want }) ?? all.first(where: { has($0.app) }) ?? all.first(where: { has($0.title) }) else { throw AgentDesk.Problem(text: "'\(want)' 창이 화면에 없다. windows로 목록을 본다") }
        return w
    }
    /// 가리킨 창의 앱 이름. 묻는 창에 번호 대신 보여 준다.
    static func app(_ want: String) -> String? { (try? list()).flatMap { try? find(want, $0).app } }
    private static func capture(_ want: String?) async throws -> AgentReply {
        let all = try list(), image: CGImage, scale: CGFloat, name: String
        if let want, !want.isEmpty {
            let w = try find(want, all)
            scale = NSScreen.screens.first { $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) }?.backingScaleFactor ?? 2
            image = try await Capture.image(ofWindow: w.id, scale: scale); name = w.app
        } else {
            guard let s = NSScreen.screens.first else { throw AgentDesk.Problem(text: "화면이 없다") }
            scale = s.backingScaleFactor; image = try await Capture.image(of: s); name = "화면"
        }
        let (fit, k) = CaptureSize.fit(image, scale: scale), url = Library.newURL("png", app: name)
        try Library.write(fit, to: url, scale: k)
        HUD.show(name == "화면" ? "에이전트가 화면을 찍었습니다" : "에이전트가 \(name) 창을 찍었습니다")
        return try await show(url)
    }
    private static func export(_ w: AnnotateWindow, _ path: String?) throws -> AgentReply {
        guard let path else { guard let u = w.keep() else { throw AgentDesk.Problem(text: "저장하지 못했다") }; return named(w, AgentReply(body: ["path": u.path])) }
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".png") else { throw AgentDesk.Problem(text: "path는 .png로 끝나는 전체 경로다") }
        guard let u = w.keep() else { throw AgentDesk.Problem(text: "저장하지 못했다") }
        let to = Library.unique(URL(fileURLWithPath: path))
        try FileManager.default.copyItem(at: u, to: to)
        return named(w, AgentReply(body: ["path": to.path]))
    }

    // MARK: 녹화

    /// 에이전트가 시작한 녹화. 사용자가 시작한 것은 건드리지 않는다.
    private static var filming: (recorder: Recorder, url: URL)?, intruders: [String] = [], veils: [String] = []
    /// 권한이나 암호를 묻는 macOS의 창. 녹화에 함께 찍히고, 사용자만 답할 수 있다.
    static let asking: Set<String> = ["UserNotificationCenter", "universalAccessAuthWarn", "SecurityAgent", "CoreServicesUIAgent", "coreautha"]
    /// 녹화하는 곳에 떠 있는 그런 창의 주인.
    static func asked(_ rect: CGRect, _ list: [[String: Any]], top: CGFloat) -> [String] {
        list.compactMap {
            guard let o = $0[kCGWindowOwnerName as String] as? String, asking.contains(o), let b = $0[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.height > 60 else { return nil }
            return rect.intersects(CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)) ? o : nil
        }
    }
    private static func asked(_ rect: CGRect) -> [String] {
        asked(rect, CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [], top: NSScreen.screens.first?.frame.maxY ?? 0)
    }
    static let warning = "macOS의 확인 창이 떠서 녹화에 함께 찍힌다. 사용자에게 직접 답해 달라고 부탁하고, 답한 뒤 다시 녹화한다"
    static let longest = 600.0, usual = 180.0
    /// 사용자의 설정에서 모양만 따른다. 마이크와 카메라, 키 입력은 사용자가 켜 두었어도 담지 않고, 알아차리고 취소할 수 있게 언제나 셋을 센다.
    static func options(_ mine: RecordOptions, sound: Bool) -> RecordOptions {
        var o = mine; o.microphone = nil; o.camera = nil; o.keys = .off; o.gif = false; o.systemAudio = sound; o.countdown = max(3, mine.countdown); return o
    }
    /// 앞에서부터 늘어놓은 창 가운데 i번째를 가리는 것. 모서리가 조금 겹친 것은 괜찮다.
    static func cover(_ i: Int, _ frames: [CGRect]) -> Int? {
        frames.indices.prefix(i).first { let c = frames[$0].intersection(frames[i]); return !c.isNull && c.width > 8 && c.height > 8 }
    }
    /// 녹화하는 창보다 앞에 나와 녹화하는 곳을 가린 다른 앱. 같은 앱이 띄운 창은 보여 주려는 것일 수 있고, Peeko의 것은 찍히지 않는다.
    static func veiled(_ id: CGWindowID, _ rect: CGRect, _ all: [Shown], me: pid_t = getpid()) -> [String] {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return [] }
        return all.prefix(i).filter { $0.pid != all[i].pid && $0.pid != me && cover(1, [$0.frame, rect]) != nil }.map(\.app)
    }
    /// 녹화에 함께 찍힌 것을 알린다. 에이전트는 보지 않고 저장할 수 있다.
    static func caution(_ asked: [String], _ veils: [String]) -> String? {
        let v = veils.isEmpty ? nil : "녹화하는 동안 다른 앱의 창(\(veils.joined(separator: ", ")))이 위를 가려 함께 찍혔다. 보이면 안 되는 내용일 수 있으니 저장하기 전에 watch로 보고, 그 부분을 잘라 내거나 사용자에게 알리고 다시 녹화한다"
        let all = [asked.isEmpty ? nil : warning, v].compactMap { $0 }; return all.isEmpty ? nil : all.joined(separator: ". ")
    }
    private static func record(_ args: [String: Any]) async throws -> AgentReply {
        guard Recorder.current == nil, !ScrollCapture.isRunning else { throw AgentDesk.Problem(text: "이미 녹화하는 중이다") }
        let limit = (args["limit"] as? NSNumber)?.doubleValue ?? usual
        guard limit >= 1, limit <= longest else { throw AgentDesk.Problem(text: "limit은 1부터 \(Int(longest))까지의 초다") }
        var all = try list(), rect: CGRect, name = "화면", target: CGWindowID?
        if let want = args["window"] as? String, !want.isEmpty {
            var w = try find(want, all)
            func hidden() -> Shown? { all.firstIndex { $0.id == w.id }.flatMap { cover($0, all.map(\.frame)) }.map { all[$0] } }
            if hidden() != nil {
                NSRunningApplication(processIdentifier: w.pid)?.activate()
                for _ in 0..<20 where hidden() != nil { try? await Moment.wait(0.1); all = try list(); w = try find("\(w.id)", all) }
            }
            // 가린 창의 내용이 대신 찍히지 않게 한다.
            if let h = hidden() { throw AgentDesk.Problem(text: "\(w.app) 창을 \(h.app) 창이 가리고 있다. 사용자에게 앞으로 꺼내 달라고 부탁한다") }
            rect = w.frame; name = w.app + " 창"; target = w.id
        } else { guard let s = NSScreen.screens.first else { throw AgentDesk.Problem(text: "화면이 없다") }; rect = s.frame }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) else { throw AgentDesk.Problem(text: "창이 화면 밖에 있다") }
        rect = rect.intersection(screen.frame).integral
        HUD.show("에이전트가 \(name)을 녹화합니다. Esc를 누르면 취소됩니다")
        guard await Recorder.start(rect, on: screen, options: options(.current, sound: args["sound"] as? Bool == true)) else { throw AgentDesk.Problem(text: "사용자가 녹화를 취소했다") }
        guard let r = Recorder.current, r.ready else { throw AgentDesk.Problem(text: "녹화를 시작하지 못했다") }
        filming = (r, r.url); intruders = []; veils = []
        // 멈추는 것을 잊어도 계속 찍히지 않는다.
        Task { [weak r] in
            let end = Date().addingTimeInterval(limit)
            while Date() < end, let r, Recorder.current === r {
                if filming?.recorder === r {
                    if intruders.isEmpty { intruders = asked(rect) }
                    if let target, let now = try? list() { for a in veiled(target, rect, now) where !veils.contains(a) { veils.append(a) } }
                }
                try? await Moment.wait(0.4)
            }
            if let r, Recorder.current === r { await r.stop(); HUD.show("정해 둔 시간이 되어 에이전트의 녹화를 끝냈습니다") }
        }
        // 확인 창은 녹화가 시작된 뒤에 뜬다.
        try? await Moment.wait(0.9)
        var body: [String: Any] = ["recording": name, "size": [Int(rect.width), Int(rect.height)], "limit": limit, "note": "보여 줄 일을 마치면 record_stop을 부른다"]
        if let c = caution(intruders, veils) { body["warning"] = c }
        return AgentReply(body: body)
    }
    private static func endRecord() async throws -> AgentReply {
        guard let f = filming else { throw AgentDesk.Problem(text: Recorder.current == nil ? "녹화하고 있지 않다" : "사용자가 시작한 녹화다. 사용자가 직접 멈춰야 한다") }
        filming = nil
        let mine = Recorder.current === f.recorder
        if mine { await f.recorder.stop() }
        // 사용자가 조금 전에 멈췄으면 파일을 마무리하는 중일 수 있다.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: f.url.path) || Rescue.pending(f.url) { try? await Moment.wait(0.1) }
        guard FileManager.default.fileExists(atPath: f.url.path) else { throw AgentDesk.Problem(text: "녹화한 파일이 없다. 사용자가 버렸을 수 있다") }
        var r = try await film(f.url); r.body["path"] = f.url.path
        if let c = caution(intruders, veils) { r.body["warning"] = c }
        if !mine { r.body["stopped"] = "사용자가 멈췄거나 정해 둔 시간이 되어 이미 끝나 있었다" }
        return r
    }
}
