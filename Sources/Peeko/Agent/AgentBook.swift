import AppKit

/// Peeko에 연결할 수 있는 에이전트.
enum AgentKind: String, CaseIterable {
    case claude, codex, gemini, cursor, code
    /// Cursor의 Mac 앱은 2026년 12월부터 Finder와 Dock에 'Grok Build'로 보인다. 명령과 주소는 그대로 cursor다.
    var title: String { switch self { case .claude: "Claude Code"; case .codex: "Codex"; case .gemini: "Gemini CLI"; case .cursor: "Cursor (Grok Build)"; case .code: "VS Code" } }
    /// MCP로 인사할 때 밝히는 이름에 들어 있는 말. Cursor는 VS Code에서 갈라져 나와 이름에 둘 다 들어 있을 수 있어 먼저 본다.
    static func named(_ name: String) -> AgentKind? {
        let n = name.lowercased(); func has(_ s: String...) -> Bool { s.contains { n.contains($0) } }
        return has("claude-code", "claude code") ? .claude : has("codex") ? .codex : has("gemini-cli", "gemini cli") ? .gemini : has("cursor") ? .cursor : has("visual studio code", "vscode") ? .code : nil
    }
    /// 만든 곳의 서명. 이것이 맞으면 스스로 밝힌 이름과 상관없이 그 에이전트다. Gemini CLI는 node로 돌아 서명이 없다.
    var signature: (team: String, ids: [String])? {
        switch self {
        case .claude: ("Q6L2SF6YDW", ["com.anthropic.claude-code"])
        case .codex: ("2DC432GLL2", ["codex"])
        case .cursor: ("VDXQ22DGB9", ["com.todesktop.230313mzl4w4u92"])
        case .code: ("UBF8T346G9", ["com.microsoft.VSCode"])
        case .gemini: nil
        }
    }
    private var app: String? { switch self { case .cursor: "com.todesktop.230313mzl4w4u92"; case .code: "com.microsoft.VSCode"; default: nil } }
    private var folder: String? { switch self { case .claude: ".claude"; case .codex: ".codex"; case .gemini: ".gemini"; default: nil } }
    /// 이 Mac에 있어 보이는지. 앱이나 설정 폴더가 있는지만 보고 안의 내용은 읽지 않는다.
    @MainActor var found: Bool {
        if let app { return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil }
        return folder.map { FileManager.default.fileExists(atPath: NSHomeDirectory() + "/" + $0) } ?? false
    }

    /// 연결하는 길. 터미널에 붙여 넣을 명령이거나, 그 앱의 설치 화면을 여는 주소다.
    enum Way: Equatable { case paste(String), open(URL) }
    func way(_ exe: String) -> Way {
        let e = "'" + exe.replacingOccurrences(of: "'", with: "'\\''") + "'"
        switch self {
        case .claude: return .paste("claude mcp add --scope user peeko -- \(e) mcp")
        case .codex: return .paste("codex mcp add peeko -- \(e) mcp")
        case .gemini: return .paste("gemini mcp add --scope user peeko \(e) mcp")
        // https://cursor.com/docs/mcp/install-links
        case .cursor: return .open(Self.link("cursor://anysphere.cursor-deeplink/mcp/install?name=peeko&config=", Self.json(["command": exe, "args": ["mcp"]]).base64EncodedString()))
        // https://code.visualstudio.com/api/extension-guides/ai/mcp
        case .code: return .open(Self.link("vscode:mcp/install?", String(decoding: Self.json(["name": "peeko", "command": exe, "args": ["mcp"]]), as: UTF8.self)))
        }
    }
    private static func link(_ head: String, _ value: String) -> URL { URL(string: head + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))! }
    static func json(_ o: [String: Any], pretty: Bool = false) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes])) ?? Data() }
    /// 그 밖의 에이전트에 붙여 넣을 설정. 많은 에이전트가 이 모양을 읽는다.
    static func settings(_ exe: String) -> String { String(decoding: json(["mcpServers": ["peeko": ["command": exe, "args": ["mcp"]] as [String: Any]]], pretty: true), as: UTF8.self) }
}

/// 어떤 에이전트가 연결되어 있고 언제 썼는지. 설정 화면이 보여 준다.
@MainActor
final class AgentBook: ObservableObject {
    static let shared = AgentBook()
    /// 연결된 적이 있는 에이전트. 이름은 에이전트가 스스로 밝힌 것이라 보여 주는 데만 쓴다.
    struct Seen: Codable, Equatable {
        var id: String, title: String, used: Date?
        /// 실제로 부른 프로그램과, 사용자가 허용했는지. 아직 묻지 않았으면 비어 있다.
        var key: String?, sure: Bool?, allowed: Bool?
    }
    /// 화면의 한 줄.
    struct Row: Equatable, Identifiable {
        enum State: Equatable { case idle, asked(String), linked(Date?), blocked }
        let id: String, title: String, state: State
        /// 이름 아래에 덧붙이는 말.
        var note: String?
    }
    static let other = "other"
    @Published private(set) var seen: [Seen] = []
    /// 연결을 누르고 기다리는 것과 그때의 안내. 앱을 다시 켜면 잊는다.
    @Published private(set) var asked: [String: String] = [:]
    @Published private(set) var found: [AgentKind] = []
    /// 방금 복사한 줄. 잠깐 '복사됨'으로 보인다.
    @Published private(set) var copied: String?
    private var turn = 0
    private let defaults: UserDefaults, exe: String, copy: (String) -> Void, open: (URL) -> Bool, look: @MainActor () -> [AgentKind]

    init(defaults: UserDefaults = .standard, exe: String = Bundle.main.executablePath ?? "",
         look: @escaping @MainActor () -> [AgentKind] = { AgentKind.allCases.filter { $0.found } },
         copy: @escaping (String) -> Void = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) },
         open: @escaping (URL) -> Bool = { NSWorkspace.shared.urlForApplication(toOpen: $0) != nil && NSWorkspace.shared.open($0) }) {
        self.defaults = defaults; self.exe = exe; self.look = look; self.copy = copy; self.open = open
        seen = defaults.data(forKey: Pref.agentSeen).flatMap { try? JSONDecoder().decode([Seen].self, from: $0) }?.filter { $0.key?.hasPrefix(AgentCaller.once) != true } ?? []
    }
    /// 설정 화면이 열릴 때마다 이 Mac에 있는 것을 다시 찾는다.
    func refresh() { let f = look(); if f != found { found = f } }

    var rows: [Row] {
        func row(_ s: Seen, _ title: String) -> Row {
            Row(id: s.id, title: title, state: s.allowed == false ? .blocked : .linked(s.used), note: s.sure == false ? L("확인되지 않은 프로그램") : s.key != nil && s.allowed == nil ? L("처음 쓸 때 허용할지 묻습니다") : nil)
        }
        var out = AgentKind.allCases.map { k in seen.first { $0.id == k.rawValue }.map { row($0, k.title) } ?? Row(id: k.rawValue, title: k.title, state: asked[k.rawValue].map { .asked($0) } ?? .idle) }.filter { r in r.state != .idle || found.contains { $0.rawValue == r.id } }
        out += seen.filter { AgentKind(rawValue: $0.id) == nil }.map { row($0, $0.title) }
        if let n = asked[Self.other] { out.append(Row(id: Self.other, title: L("그 밖의 에이전트"), state: .asked(n))) }
        return out
    }
    /// 아직 줄이 없는 것. 메뉴에서 고른다.
    var rest: [AgentKind] { let r = rows; return AgentKind.allCases.filter { k in !r.contains { $0.id == k.rawValue } } }
    var linked: Bool { !seen.isEmpty }

    /// 연결을 시작한다. 이미 연결된 것이면 방법만 다시 준다.
    func connect(_ id: String) {
        let k = AgentKind(rawValue: id)
        switch k?.way(exe) {
        case .paste(let s): put(s, id); asked[id] = L("터미널에 붙여 넣고 \(k!.title)를 새로 열면 연결됩니다")
        case .open(let u): asked[id] = open(u) ? L("\(k!.title)에서 설치를 누르면 연결됩니다") : L("\(k!.title)를 찾지 못했습니다. 설치한 뒤 다시 누르세요")
        case nil: put(AgentKind.settings(exe), id); asked[id] = L("그 에이전트의 MCP 설정에 붙여 넣으면 연결됩니다")
        }
        if seen.contains(where: { $0.id == id }) { asked[id] = nil }
    }
    private func put(_ s: String, _ id: String) {
        copy(s); copied = id; turn += 1; let now = turn
        Task { try? await Moment.wait(1.6); if now == turn { copied = nil } }
    }
    func pastes(_ id: String) -> Bool { if case .open = AgentKind(rawValue: id)?.way(exe) { false } else { true } }

    /// 에이전트가 인사하거나(used가 아님) 도구를 썼다.
    /// 누구인지는 who로 정하고, 스스로 밝힌 이름은 확인되지 않은 프로그램을 부르는 데만 쓴다.
    func met(_ name: String, used: Bool, at: Date = Date(), who: AgentCaller? = nil) {
        let said = Self.clean(name), clean = who?.maker != nil || said.isEmpty ? who?.name ?? said : said
        // `gemini mcp list`는 연결되는지 보려고 이 이름으로 인사만 한다. 에이전트가 아니다.
        guard !clean.isEmpty, used || said != "mcp-test-client" else { return }
        let k = who?.maker != nil ? who?.kind : AgentKind.named(clean), id = place(k, clean, who)
        if let i = seen.firstIndex(where: { $0.id == id }) {
            // 잇따라 쓸 때마다 저장하지 않는다.
            let was = seen[i]
            if used, was.used.map({ at.timeIntervalSince($0) > 5 }) ?? true { seen[i].used = at }
            // 허용은 그 프로그램에만 한다.
            if let who, seen[i].key != who.key, seen[i].allowed == true { seen[i].allowed = nil }
            if let who { seen[i].key = who.key; seen[i].sure = who.maker != nil }
            if seen[i] != was { save() }
        } else {
            // 이름을 바꿔 가며 부르는 것이 있어도 목록이 끝없이 늘지 않는다.
            let old = seen.filter { AgentKind(rawValue: $0.id) == nil }
            if k == nil, old.count >= 6 {
                // 사용자가 답해 둔 것은 나중에 지운다.
                let last = old.min { ($0.allowed == nil ? 0 : 1, $0.used ?? .distantPast) < ($1.allowed == nil ? 0 : 1, $1.used ?? .distantPast) }; seen.removeAll { $0.id == last?.id }
            }
            seen.append(Seen(id: id, title: k?.title ?? clean, used: used ? at : nil, key: who?.key, sure: who.map { $0.maker != nil })); save()
            if k == nil { asked[Self.other] = nil }
        }
        if asked[id] != nil { asked[id] = nil }
    }
    /// 이름은 밖에서 온 글이다. 한 줄로 짧게 줄인다.
    nonisolated static func clean(_ s: String, _ most: Int = 40) -> String {
        String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format }.prefix(most).map(Character.init)).trimmingCharacters(in: .whitespaces)
    }
    /// 이 프로그램의 줄. 이름이 같아도 실제 프로그램이 다르면 다른 줄이고, 서명으로 확인된 쪽이 그 에이전트의 자리를 갖는다.
    private func place(_ k: AgentKind?, _ name: String, _ who: AgentCaller?) -> String {
        let id = k?.rawValue ?? "name:" + name.lowercased()
        guard let who else { return id }
        if let i = seen.firstIndex(where: { $0.key == who.key }) { return seen[i].id }
        guard let i = seen.firstIndex(where: { $0.id == id }), let other = seen[i].key else { return id }
        guard who.maker != nil, seen[i].sure != true else {
            // 새 버전이 다른 폴더에 깔리고 앞의 것은 없어졌으면 그 자리를 잇고, 다시 묻는다.
            if seen[i].sure == false, other.hasPrefix("file:"), let f = other.split(separator: "|").last.map({ $0.hasPrefix("file:") ? String($0.dropFirst(5)) : String($0) }), !FileManager.default.fileExists(atPath: f) { seen[i].allowed = nil; return id }
            return who.key
        }
        seen[i].id = other
        return id
    }
    /// 사용자가 정한 것. 아직 묻지 않았으면 nil.
    func allowed(_ who: AgentCaller) -> Bool? { seen.first { $0.key == who.key }?.allowed }
    func allow(_ on: Bool, key: String) { if let i = seen.firstIndex(where: { $0.key == key }) { seen[i].allowed = on; save(); decided?(key, on) } }
    /// 어떤 프로그램인지 아직 모르는 줄은 미리 허용하지 않고, 처음 쓸 때 묻는다.
    func allow(_ on: Bool, id: String) {
        guard let i = seen.firstIndex(where: { $0.id == id }) else { return }
        if let k = seen[i].key { allow(on, key: k) } else { seen[i].allowed = on ? nil : false; save() }
    }
    /// 허용하거나 막으면 불린다. 묻고 있던 창이 함께 닫힌다.
    var decided: ((String, Bool) -> Void)?

    /// 목록에서만 지운다. 허용한 것도 잊어 다음에 다시 묻는다. 그 에이전트의 설정은 남아 있다.
    func forget(_ id: String) { seen.removeAll { $0.id == id }; asked[id] = nil; save() }
    private func save() { defaults.set(try? JSONEncoder().encode(seen), forKey: Pref.agentSeen) }

    nonisolated static func when(_ used: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let used else { return L("연결됨") }
        let s = now.timeIntervalSince(used)
        if s < 60 { return L("방금 사용") }
        if s < 3600 { return L("\(Int(s / 60))분 전 사용") }
        if calendar.isDate(used, inSameDayAs: now) { return L("\(Int(s / 3600))시간 전 사용") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(used, inSameDayAs: y) { return L("어제 사용") }
        let d = calendar.dateComponents([.month, .day], from: used); return L("\(d.month ?? 0)월 \(d.day ?? 0)일 사용")
    }
}
