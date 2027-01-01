import AppKit

/// 완성본과 원본의 사이. 완성본은 어느 원본에서 어떤 편집으로 나왔는지만 적어 둔다. 원본을 한 벌 더 두지 않는다.
enum Role {
    case film, source
    var name: String { self == .film ? L("완성본‖꼬리표") : L("원본") }
    var note: String { self == .film ? L("편집해서 만든 영상. 열면 이어서 편집합니다") : L("이 원본으로 만든 완성본이 있습니다") }
}

extension Tie {
    /// 완성본을 만든 원본. 이름을 바꾸거나 옮겨도 지문으로 알아본다.
    struct Source: Codable, Equatable {
        var path: String, print: String, bookmark: Data?
        /// 저장할 때 고른 화질과 초당 장수.
        var quality: String?, pace: Int?
    }
    /// 완성본을 저장할 때의 편집. 나중에 고쳐도 바뀌지 않는다.
    var made: URL { folder.appendingPathComponent("made.json") }
    /// 완성본을 열어 고치고 있는, 아직 새로 저장하지 않은 편집.
    var next: URL { folder.appendingPathComponent("next.json") }
    /// 이 완성본의 지금 편집.
    var current: URL { FileManager.default.fileExists(atPath: next.path) ? next : made }
    /// Peeko가 녹화한 그대로인 것이 확실한지. 전에 저장한 완성본과 가려낸다.
    var isTaken: Bool { card.from == nil && card.pack == nil && (card.shot == true || card.raw != nil || FileManager.default.fileExists(atPath: clicks.path)) }
}

extension Ties {
    static let changed = Notification.Name("peeko.ties")
    private static func tell() { DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) } }

    // MARK: 적기

    /// out이 source에서 나왔다고 적고 그 자리를 돌려준다. 적을 것이 없으면 nil.
    @discardableResult static func link(_ out: URL, from source: URL, work: Data? = nil, quality: String? = nil, pace: Int? = nil) throws -> Tie? {
        guard let p = print(source) else { throw CaptureError(L("원본을 읽을 수 없습니다.")) }
        let t = try make(out)
        // 고친 것이 없어 똑같은 파일이면 완성본이 아니다.
        guard t.card.print != p else { return nil }
        if let work { try work.write(to: t.made, options: .atomic); try? FileManager.default.removeItem(at: t.next) }
        try change(t) { $0.from = .init(path: source.real.path, print: p, bookmark: mark(source), quality: quality, pace: pace) }
        tell(); return t
    }
    /// 저장을 누른 것과 녹화한 것을 적어 둔다. 오래된 것을 치울 때 가려낸다.
    static func keep(_ url: URL) { if let t = find(url) ?? (try? make(url)), t.card.kept != true { try? change(t) { $0.kept = true } } }
    static func shot(_ url: URL) { if let t = try? make(url) { try? change(t) { $0.shot = true } } }
    /// 옮긴 원본을 직접 골라 준 것. 내용이 다르면 받지 않는다.
    static func adopt(_ source: URL, for film: URL) -> Bool {
        guard let t = find(film), let from = t.card.from, print(source) == from.print else { return false }
        do { try change(t) { $0.from?.path = source.real.path; $0.from?.bookmark = mark(source) } } catch { return false }
        tell(); return true
    }

    // MARK: 찾기

    enum Origin: Equatable { case none, lost, here(URL) }
    /// 이 완성본을 만든 원본.
    static func origin(_ film: URL) -> Origin {
        guard let t = find(film), let from = t.card.from else { return .none }
        func fits(_ u: URL) -> Bool {
            guard FileManager.default.fileExists(atPath: u.path), !u.path.contains("/.Trash") else { return false }
            // 클라우드에만 있는 것은 읽으면 통째로 내려받게 되므로 자리로 믿는다.
            return Vault.isAway(u) ? u.real.path == from.path : print(u) == from.print
        }
        let first = URL(fileURLWithPath: from.path)
        if fits(first) { return .here(first) }
        var stale = false
        let marked = from.bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) }
        // 이어 붙이려고 따로 둔 한 벌은 사용자의 파일이 아니다.
        let same = all().filter { $0.card.print == from.print }.map { URL(fileURLWithPath: $0.card.path) }.filter { $0.deletingLastPathComponent().path != Joined.folder.real.path }.sorted { $0.path < $1.path }
        guard let u = ([marked].compactMap { $0 } + same).first(where: fits)?.real else { return .lost }
        let at = URL(fileURLWithPath: u.path)
        try? change(t) { $0.from?.path = at.path; $0.from?.bookmark = mark(at) }
        return .here(at)
    }
    /// 이 원본으로 만든 완성본들. 최근 것부터.
    static func films(of source: URL) -> [URL] {
        guard let p = stamp(source) else { return [] }
        func born(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return living().filter { $0.card.from?.print == p }.map { URL(fileURLWithPath: $0.card.path) }.sorted { born($0) > born($1) }
    }
    /// 완성본이 아직 있는 원본의 지문들.
    static func sources() -> Set<String> { Set(living().compactMap(\.card.from?.print)) }
    static func roles(_ urls: [URL]) -> [URL: Role] {
        let held = sources(); var out: [URL: Role] = [:]
        for u in urls {
            if let t = find(u), t.card.from != nil { out[u] = .film } else if !held.isEmpty, let p = stamp(u), held.contains(p) { out[u] = .source }
        }
        return out
    }
    private static func living() -> [Tie] { all().filter { $0.card.from != nil && FileManager.default.fileExists(atPath: $0.card.path) } }
    /// 읽으면 내려받게 되는 파일은 전에 적어 둔 지문을 쓴다.
    static func stamp(_ u: URL) -> String? { Vault.isAway(u) ? find(u)?.card.print : print(u) }
}

/// 선반과 기록이 함께 쓰는 메뉴 줄.
@MainActor
enum RoleMenu {
    /// 완성본이면 합쳐진 영상으로 열기와 원본 보기, 원본이면 완성본 보기.
    static func items(_ u: URL, _ role: Role?, flat: @escaping (URL) -> Void, reveal: @escaping ([URL]) -> Void) -> [NSMenuItem] {
        switch role {
        case nil: []
        case .source: [RunItem(L("완성본 보기"), "film.stack") { reveal(Ties.films(of: u)) }]
        case .film:
            [RunItem(L("완성본으로 열기"), "film") { flat(u) },
             RunItem(L("원본 보기"), "arrow.turn.up.left") { if case .here(let s) = Ties.origin(u) { reveal([s]) } else { HUD.show(L("원본을 찾을 수 없습니다. 완성본을 열면 원본을 직접 고를 수 있습니다")) } }]
        }
    }
}
