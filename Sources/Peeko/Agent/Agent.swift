import AppKit

/// 켜 둔 Peeko가 에이전트의 요청을 받는 곳. 사용자가 설정에서 켰을 때만 열린다.
@MainActor
enum Agent {
    private static var port: AgentPort?, last: Task<AgentReply, Never>?
    static var on: Bool { UserDefaults.standard.bool(forKey: Pref.agent) }
    static func sync() {
        if on, port == nil { port = AgentPort { tool, args in await Agent.handle(tool, args) } } else if !on { port?.stop(); port = nil }
    }
    /// Claude Code에 붙이는 명령.
    static var command: String { "claude mcp add --scope user peeko -- '\(Bundle.main.executablePath ?? "")' mcp" }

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
                return try await show(u)
            case "look": let w = try pick(args); w.settle(); return await named(w, w.desk.look())
            case "annotate": let w = try pick(args); w.settle(); return await named(w, w.desk.annotate(args["marks"] as? [[String: Any]] ?? [], pace: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .zero : .milliseconds(140)))
            case "hide_private": let w = try pick(args); w.settle(); return await named(w, w.desk.hide())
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
        for _ in 0..<600 where MovieEditor.open[u] == nil { try? await Task.sleep(for: .milliseconds(50)) }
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

    private struct Shown { let id: CGWindowID, app: String, title: String, size: CGSize, frame: CGRect }
    private static func list() throws -> [Shown] {
        guard CGPreflightScreenCaptureAccess() else { throw AgentDesk.Problem(text: "Peeko에 화면 기록 권한이 없다. 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 켜 달라고 사용자에게 부탁한다") }
        let names = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).reduce(into: [CGWindowID: (String, String)]()) {
            if let id = $1[kCGWindowNumber as String] as? CGWindowID { $0[id] = ($1[kCGWindowOwnerName as String] as? String ?? "", $1[kCGWindowName as String] as? String ?? "") }
        }
        return Capture.windowsFrontToBack().map { Shown(id: $0.id, app: names[$0.id]?.0 ?? "", title: names[$0.id]?.1 ?? "", size: $0.frame.size, frame: $0.frame) }
    }
    private static func windows() async throws -> AgentReply {
        AgentReply(body: ["windows": try list().map { ["id": "\($0.id)", "app": $0.app, "title": $0.title, "size": [Int($0.size.width), Int($0.size.height)]] as [String: Any] }])
    }
    private static func capture(_ want: String?) async throws -> AgentReply {
        let all = try list(), image: CGImage, scale: CGFloat, name: String
        if let want, !want.isEmpty {
            func has(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(want) }
            guard let w = all.first(where: { "\($0.id)" == want }) ?? all.first(where: { has($0.app) }) ?? all.first(where: { has($0.title) }) else { throw AgentDesk.Problem(text: "'\(want)' 창이 화면에 없다. windows로 목록을 본다") }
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
}
