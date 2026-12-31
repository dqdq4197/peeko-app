import Darwin
import Foundation
import os
import Security

/// 실제로 Peeko를 부른 프로그램. 에이전트가 스스로 밝힌 이름은 누구나 지어낼 수 있어, 통로 반대편의 프로세스를 macOS에 물어 알아낸다.
struct AgentCaller: Equatable, Sendable {
    /// 허용한 것을 기억하는 이름. 서명이 있으면 만든 곳과 앱, 없으면 실행 파일의 자리다.
    var key: String
    var name: String
    /// 서명으로 확인한 만든 곳. 없으면 누구인지 확인되지 않은 것이다.
    var maker: String?
    /// 실제로 실행된 파일. 스크립트면 실행기가 아니라 그 스크립트다.
    var file: String?
    var kind: AgentKind?
    /// 아이콘을 가져올 앱.
    var app: String?
    /// 다음에도 같은 것인지 알아볼 수 있는지. 아니면 그 프로세스가 도는 동안만 기억한다.
    var keeps: Bool { !key.hasPrefix(Self.once) }
    static let once = "run:"

    /// 소켓에 연결한 프로그램. `Peeko mcp`가 말을 옮긴 것이면 그것을 켠 프로그램을 찾는다.
    static func at(_ socket: Int32) -> AgentCaller {
        var pid = pid_t(), size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return unknown(0) }
        var token = audit_token_t(); size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return unknown(pid) }
        let data = withUnsafeBytes(of: &token) { Data($0) }
        guard isPeeko(code([kSecGuestAttributeAudit: data])) else { return trace(pid) }
        guard let me = Running(pid) else { return unknown(pid) }
        return trace(me.parent, else: pid)
    }

    /// 셸과 macOS에 든 명령(nc 등)은 심부름만 하므로 지나쳐, 일을 시킨 프로그램까지 올라간다. 이것의 Apple 서명은 시킨 쪽을 보증하지 않는다.
    static func trace(_ start: pid_t, else spare: pid_t? = nil) -> AgentCaller {
        var pid = start
        for _ in 0..<16 {
            guard pid > 1, let p = Running(pid) else { break }
            let made = known.withLock { $0[p.mark] }
            if let made { return made }
            let base = Self.base(p.path), system = ["/bin/", "/sbin/", "/usr/"].contains { p.path.hasPrefix($0) } && !p.path.hasPrefix("/usr/local/")
            if system, ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "login", "env"].contains(base) {
                if let s = p.script(of: base) { return keep(p, unsure(s.file, runner: p.path, mark: s.plain ? nil : p.mark)) }
                pid = p.parent; continue
            }
            // node나 python으로 도는 것은 실행기의 서명이 그 프로그램을 보증하지 않는다.
            if runners.contains(base) {
                guard let s = p.script(of: base) else { return keep(p, unsure(p.path, mark: p.mark)) }
                return keep(p, unsure(s.file, runner: p.path, mark: s.plain ? nil : p.mark))
            }
            if system { pid = p.parent; continue }
            return keep(p, signed(p) ?? unsure(p.path))
        }
        return unknown(spare ?? start)
    }
    private static let runners: Set = ["node", "bun", "deno", "ruby", "perl", "python", "php", "java", "lua", "tclsh", "wish", "expect", "osascript", "pwsh", "bash", "zsh", "fish", "sh", "dash", "ksh"]
    /// 뒤에 붙은 버전을 뗀 이름. python3.13과 perl5.34도 같은 실행기다.
    static func base(_ path: String) -> String {
        let s = (path as NSString).lastPathComponent.lowercased(), cut = s.prefix { !$0.isNumber }
        let t = cut.hasSuffix("-") ? String(cut.dropLast()) : String(cut)
        return runners.contains(t) ? t : s
    }
    /// 도는 동안 업데이트로 파일이 바뀌면 서명을 다시 볼 수 없다. 처음 인사할 때 본 것을 그 프로세스가 끝날 때까지 쓴다.
    private static let known = OSAllocatedUnfairLock<[String: AgentCaller]>(initialState: [:])
    private static func keep(_ p: Running, _ c: AgentCaller) -> AgentCaller {
        known.withLock { if $0.count > 200 { $0 = [:] }; $0[p.mark] = c }; return c
    }
    private static func unknown(_ pid: pid_t) -> AgentCaller { AgentCaller(key: once + (Running(pid)?.mark ?? "\(pid)"), name: L("알 수 없는 프로그램")) }
    private static func unsure(_ file: String, runner: String? = nil, mark: String? = nil) -> AgentCaller {
        AgentCaller(key: mark.map { once + $0 } ?? "file:" + (runner.map { $0 + "|" } ?? "") + file, name: (file as NSString).lastPathComponent, file: file)
    }

    // MARK: 서명

    private static func code(_ who: [CFString: Any]) -> SecCode? {
        var c: SecCode?; return SecCodeCopyGuestWithAttributes(nil, who as CFDictionary, [], &c) == errSecSuccess ? c : nil
    }
    private static func need(_ s: String) -> SecRequirement? { var r: SecRequirement?; SecRequirementCreateWithString(s as CFString, [], &r); return r }
    private static func isPeeko(_ c: SecCode?) -> Bool {
        var me: SecCode?, still: SecStaticCode?, need: SecRequirement?
        guard let c, SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &need) == errSecSuccess, let need else { return false }
        return SecCodeCheckValidity(c, [], need) == errSecSuccess
    }
    /// Apple이 보증한 인증서로 서명했고 그 뒤로 바뀌지 않은 것만 인정한다.
    private static func signed(_ p: Running) -> AgentCaller? {
        guard let c = code([kSecGuestAttributePid: p.pid]), let generic = need("anchor apple generic"), SecCodeCheckValidity(c, [], generic) == errSecSuccess else { return nil }
        guard Running(p.pid)?.mark == p.mark else { return nil }   // 살피는 사이에 다른 프로그램이 되었으면 믿지 않는다.
        let apple = need("anchor apple").map { SecCodeCheckValidity(c, [], $0) == errSecSuccess } ?? false
        guard let own = facts(c) else { return nil }
        let team = apple ? "apple" : own.team
        guard let team, let maker = apple ? "Apple" : own.maker else { return nil }
        // 도우미 프로그램은 그것을 담은 앱으로 본다. 만든 곳이 같을 때만이다.
        var id = own.id, name = (p.path as NSString).lastPathComponent, app: String?
        if let r = p.path.range(of: ".app/") {
            let outer = String(p.path[..<r.lowerBound]) + ".app", url = URL(fileURLWithPath: outer)
            var still: SecStaticCode?
            if SecStaticCodeCreateWithPath(url as CFURL, [], &still) == errSecSuccess, let still, let f = facts(still), apple || f.team == team {
                let b = Bundle(url: url)
                id = f.id; app = outer
                name = b?.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? b?.infoDictionary?["CFBundleDisplayName"] as? String ?? b?.infoDictionary?["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
            }
        }
        let kind = AgentKind.allCases.first { $0.signature.map { $0.team == team && $0.ids.contains(id) } ?? false }
        return AgentCaller(key: "sign:\(team):\(id)", name: kind?.title ?? name, maker: maker, file: p.path, kind: kind, app: app)
    }
    private static func facts(_ c: SecStaticCode) -> (id: String, team: String?, maker: String?)? {
        var i: CFDictionary?
        guard SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &i) == errSecSuccess, let d = i as? [CFString: Any], let id = d[kSecCodeInfoIdentifier] as? String else { return nil }
        let leaf = (d[kSecCodeInfoCertificates] as? [SecCertificate])?.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        return (id, d[kSecCodeInfoTeamIdentifier] as? String, leaf.map(maker))
    }
    private static func facts(_ c: SecCode) -> (id: String, team: String?, maker: String?)? {
        var s: SecStaticCode?; return SecCodeCopyStaticCode(c, [], &s) == errSecSuccess ? s.flatMap(facts) : nil
    }
    /// "Developer ID Application: 회사 (팀)"에서 회사만.
    static func maker(_ s: String) -> String {
        var s = s.split(separator: ":", maxSplits: 1).last.map(String.init) ?? s
        if s.hasSuffix(")"), let r = s.range(of: " (", options: .backwards) { s = String(s[..<r.lowerBound]) }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// 돌고 있는 프로세스 하나.
struct Running {
    let pid: pid_t, parent: pid_t, path: String
    /// 번호는 다시 쓰이므로 시작한 때를 함께 적는다.
    let mark: String

    init?(_ pid: pid_t) {
        var b = proc_bsdinfo(), text = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, Int32(MemoryLayout<proc_bsdinfo>.size)) == MemoryLayout<proc_bsdinfo>.size,
              proc_pidpath(pid, &text, UInt32(text.count)) > 0 else { return nil }
        self.pid = pid; parent = pid_t(b.pbi_ppid); path = String(cString: text); mark = "\(pid):\(b.pbi_start_tvsec).\(b.pbi_start_tvusec)"
    }

    /// 실행할 때 준 말.
    var arguments: [String] {
        var id: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&id, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var raw = [UInt8](repeating: 0, count: size)
        guard sysctl(&id, 3, &raw, &size, nil, 0) == 0, size > 4 else { return [] }
        let n = raw.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }, rest = raw[4..<size]
        guard let end = rest.firstIndex(of: 0), let begin = rest[end...].firstIndex(where: { $0 != 0 }) else { return [] }
        return rest[begin...].split(separator: 0, maxSplits: max(0, n), omittingEmptySubsequences: false).prefix(n).map { String(decoding: $0, as: UTF8.self) }
    }
    private var folder: String? {
        var v = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, Int32(MemoryLayout<proc_vnodepathinfo>.size)) == MemoryLayout<proc_vnodepathinfo>.size else { return nil }
        return withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }
    /// 실행기가 돌리는 스크립트. plain이 아니면 다른 코드가 함께 끼어들 수 있어 파일만으로는 같은 것인지 알 수 없다.
    func script(of runner: String) -> (file: String, plain: Bool)? {
        guard let s = Self.script(in: arguments, runner: runner) else { return nil }
        let full = s.file.hasPrefix("/") ? s.file : (folder ?? "/") + "/" + s.file
        guard FileManager.default.fileExists(atPath: full) else { return nil }
        return (URL(fileURLWithPath: full).resolvingSymlinksInPath().path, s.plain)
    }
    static func script(in args: [String], runner: String) -> (file: String, plain: Bool)? {
        var plain = true, skip = false
        for a in args.dropFirst() {
            if skip { skip = false; continue }
            if !a.hasPrefix("-") {
                // `bun run 파일`, `deno run 파일`
                if ["bun", "deno"].contains(runner), a == "run" { continue }
                return (a, plain)
            }
            // 글로 준 코드를 돌리는 것이라 파일이 없다.
            if ["-e", "--eval", "-p", "--print", "-m", "-", "-cp", "-classpath", "--class-path"].contains(a) || a == "-c" || !a.hasPrefix("--") && a.hasSuffix("c") && runner.hasSuffix("sh") { return nil }
            if ["-r", "--require", "--import", "--loader", "--experimental-loader"].contains(a) { plain = false; skip = true }
            else if ["--require=", "--import=", "--loader=", "--experimental-loader=", "--inspect"].contains(where: a.hasPrefix) { plain = false }
            else if runner.hasPrefix("python"), ["-W", "-X"].contains(a) { skip = true }
        }
        return nil
    }
}
