import Foundation

/// 켜 둔 Peeko와 에이전트를 잇는 통로. 이 Mac의 같은 사용자만 쓸 수 있는 소켓이고 네트워크에는 열리지 않는다.
/// 연결 하나에 요청 한 줄, 대답 한 줄이다.
final class AgentPort: @unchecked Sendable {
    static var path: String {
        ProcessInfo.processInfo.environment["PEEKO_SOCKET"] ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Peeko/agent.sock").path
    }
    private let queue = DispatchQueue(label: "peeko.agent", attributes: .concurrent), path: String
    private var fd: Int32 = -1, source: DispatchSourceRead?
    typealias Handler = @Sendable (String, [String: Any]) async -> AgentReply

    private static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let b = Array(path.utf8CString)
        guard b.count <= MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { p in b.withUnsafeBytes { p.copyMemory(from: $0) } }
        return a
    }
    private static func call(_ a: sockaddr_un, _ f: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = a; return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    init?(path: String = AgentPort.path, handle: @escaping Handler) {
        self.path = path
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // 다른 Peeko가 이미 받고 있으면 빼앗지 않는다. 아무도 받지 않는 것은 지난번에 남은 것이다.
        guard let a = Self.address(path) else { return nil }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0); let busy = Self.call(a) { connect(probe, $0, $1) } == 0; close(probe)
        guard !busy else { return nil }
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let old = umask(0o177), bound = Self.call(a) { bind(fd, $0, $1) }; umask(old)
        guard fd >= 0, bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else { if fd >= 0 { close(fd) }; return nil }
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue), server = fd
        s.setEventHandler { [queue] in
            let c = accept(server, nil, nil); guard c >= 0 else { return }
            var uid = uid_t(), gid = gid_t(), on: Int32 = 1
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); return }
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var wait = timeval(tv_sec: 10, tv_usec: 0); setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            queue.async {
                guard let line = Self.line(c), let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let tool = o["tool"] as? String else { close(c); return }
                let args = o["arguments"] as? [String: Any] ?? [:]
                Task {
                    let r = await handle(tool, args).result
                    queue.async { Self.send(c, r); close(c) }
                }
            }
        }
        s.setCancelHandler { close(server) }
        s.resume(); source = s
    }
    func stop() { source?.cancel(); source = nil; unlink(path) }
    deinit { source?.cancel() }

    private static func line(_ c: Int32) -> Data? {
        var out = Data(), part = [UInt8](repeating: 0, count: 65536)
        while out.count < 64 << 20 {
            let n = read(c, &part, part.count)
            if n <= 0 { return nil }
            out.append(contentsOf: part[0..<n])
            if part[n - 1] == 10 { return out.dropLast() }
        }
        return nil
    }
    @discardableResult private static func send(_ c: Int32, _ o: [String: Any]) -> Bool {
        guard var d = try? JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes) else { return false }
        d.append(10)
        return d.withUnsafeBytes { b in
            var at = 0
            while at < b.count { let n = write(c, b.baseAddress! + at, b.count - at); if n <= 0 { return false }; at += n }
            return true
        }
    }

    /// 에이전트 쪽에서 요청 하나를 보내고 기다린다.
    static func ask(_ tool: String, _ args: [String: Any], path: String = AgentPort.path) -> [String: Any] {
        let off = AgentReply.fail("Peeko에 연결하지 못했다. Peeko를 열고 설정 › \(SettingsPane.agent.title)에서 'AI 에이전트가 Peeko를 쓰도록 허용'을 켜 달라고 사용자에게 부탁한다").result
        guard let a = address(path) else { return off }
        let c = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(c) }
        var on: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard call(a, { connect(c, $0, $1) }) == 0, send(c, ["tool": tool, "arguments": args]) else { return off }
        guard let d = line(c), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return AgentReply.fail("Peeko가 대답하지 않았다").result }
        return o
    }
}

/// `Peeko mcp`: 에이전트가 켜는 MCP 서버. 말만 옮기고 실제 일은 켜 둔 앱이 한다.
/// `Peeko agent <도구> '<JSON>'`: 터미널에서 도구 하나를 바로 쓴다.
enum AgentRelay {
    static func run(_ args: [String]) -> Int32? {
        switch args.dropFirst().first {
        case "mcp":
            while let line = readLine() { if let r = answer(line) { print(r); fflush(stdout) } }
            return 0
        case "agent":
            let a = Array(args.dropFirst(2)), names = AgentTools.list.compactMap { $0["name"] as? String }
            guard let tool = a.first, names.contains(tool) else { print("쓰는 법: Peeko agent <\(names.joined(separator: "|"))> '<JSON>'"); return 2 }
            guard let o = try? JSONSerialization.jsonObject(with: Data((a.count > 1 ? a[1] : "{}").utf8)) as? [String: Any] else { print("JSON을 읽을 수 없습니다"); return 2 }
            let r = AgentPort.ask(tool, o)
            for c in r["content"] as? [[String: Any]] ?? [] { if let t = c["text"] as? String { print(t) } }
            return r["isError"] as? Bool == true ? 1 : 0
        default: return nil
        }
    }
    /// 요청마다 버전을 적는 새 규격과, 처음에 한 번 인사(initialize)하고 시작하는 옛 규격들. 에이전트마다 쓰는 것이 달라 둘 다 받는다.
    /// https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning
    static let latest = "2026-07-28", greeted = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]

    /// 요청 한 줄에 대한 대답 한 줄. 대답이 필요 없는 알림이면 nil.
    static func answer(_ line: String, path: String = AgentPort.path) -> String? {
        func out(_ o: [String: Any]) -> String? { (try? JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes)).map { String(decoding: $0, as: UTF8.self) } }
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            return line.trimmingCharacters(in: .whitespaces).isEmpty ? nil : out(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "JSON이 아니다"]])
        }
        guard let id = o["id"], !(id is NSNull) else { return nil }
        let method = o["method"] as? String ?? "", p = o["params"] as? [String: Any] ?? [:], meta = p["_meta"] as? [String: Any] ?? [:], key = "io.modelcontextprotocol/"
        let me: [String: Any] = ["name": "peeko", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"]
        let asked = meta[key + "protocolVersion"] as? String, modern = asked != nil || method == "server/discover"
        /// keeps: 받은 쪽이 한동안 기억해 두어도 되는 목록인지.
        func ok(_ r: [String: Any], keeps: Bool = false) -> String? {
            var r = r
            if modern { r["resultType"] = "complete"; r["_meta"] = [key + "serverInfo": me]; if keeps { r["ttlMs"] = 3_600_000; r["cacheScope"] = "public" } }
            return out(["jsonrpc": "2.0", "id": id, "result": r])
        }
        func bad(_ c: Int, _ m: String, _ data: [String: Any]? = nil) -> String? {
            var e: [String: Any] = ["code": c, "message": m]; e["data"] = data
            return out(["jsonrpc": "2.0", "id": id, "error": e])
        }
        if modern {
            guard let asked else { return bad(-32602, "_meta에 \(key)protocolVersion이 없다") }
            guard asked == latest else { return bad(-32022, "Unsupported protocol version", ["supported": [latest], "requested": asked]) }
            guard meta[key + "clientCapabilities"] is [String: Any] else { return bad(-32602, "_meta에 \(key)clientCapabilities가 없다") }
        }
        let able: [String: Any] = ["tools": [String: Any]()]
        switch method {
        case "server/discover": return ok(["supportedVersions": [latest], "capabilities": able, "instructions": AgentTools.guide], keeps: true)
        case "initialize" where !modern:
            let v = p["protocolVersion"] as? String ?? ""
            return ok(["protocolVersion": greeted.contains(v) ? v : greeted.last!, "capabilities": able, "serverInfo": me, "instructions": AgentTools.guide])
        case "ping" where !modern: return ok([:])
        case "tools/list": return ok(["tools": AgentTools.list], keeps: true)
        case "tools/call":
            guard let n = p["name"] as? String, AgentTools.list.contains(where: { $0["name"] as? String == n }) else { return bad(-32602, "없는 도구다") }
            return ok(AgentPort.ask(n, p["arguments"] as? [String: Any] ?? [:], path: path))
        default: return bad(-32601, "모르는 요청이다")
        }
    }
}
