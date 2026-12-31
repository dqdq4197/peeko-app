import CryptoKit
import Foundation

/// 캡처와 녹화의 편집 정보를 앱 폴더에 두고 파일과 이어 준다.
/// 파일에는 아무것도 붙이지 않는다. 이름을 바꾸거나 옮기거나 클라우드를 거쳐 와도 내용이 같으면 같은 파일로 알아본다.
/// 편집 정보 하나가 폴더 하나다. 따로 적은 목록이 없어서 한 곳이 망가져도 나머지는 그대로다.
struct Tie: Equatable {
    struct Card: Codable, Equatable {
        var path: String, print: String
        /// 이름을 바꾸거나 옮겨도 macOS가 같은 파일을 찾아 준다.
        var bookmark: Data?
        /// 포인터 없는 원본의 폴더 이름.
        var raw: String?
        /// 이어서 편집할 파일에서 꺼낸 것이면 그 파일의 번호.
        var pack: String?
        /// 완성본이면 그것을 만든 원본.
        var from: Source?
        /// 저장을 누른 것, 녹화한 그대로인 것.
        var kept: Bool?, shot: Bool?
        /// 파일을 처음 찾지 못한 때.
        var gone: Date?
    }
    let folder: URL
    var card: Card
    var image: URL { folder.appendingPathComponent("image").appendingPathExtension(Project.ext) }
    var work: URL { folder.appendingPathComponent("work.json") }
    var clicks: URL { folder.appendingPathComponent("clicks.json") }
    /// 스크롤을 살펴본 기록. 언제든 다시 만들 수 있다.
    var glide: URL { folder.appendingPathComponent("glides.json") }
    /// 배경 사진의 사본. 다른 Mac에서 온 것에만 있다.
    var picture: URL { folder.appendingPathComponent("picture.jpg") }
    var hasImage: Bool { FileManager.default.fileExists(atPath: image.path) }
}

enum Ties {
    nonisolated(unsafe) static var folder: URL = Library.home.appendingPathComponent("notes", isDirectory: true) { didSet { lock.withLock { known = [:]; seen = nil } } }
    private static let lock = NSRecursiveLock()
    /// 폴더를 읽어 만든 목록. 언제든 다시 만들 수 있다.
    nonisolated(unsafe) private static var known: [String: Tie] = [:]
    nonisolated(unsafe) private static var seen: Date?
    /// 파일이 없어진 뒤 편집 정보를 남겨 두는 동안.
    static let wait: TimeInterval = 7 * 86_400

    /// 내용의 지문. 큰 파일은 크기와 네 곳만 본다.
    static func print(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url), let size = try? h.seekToEnd(), size > 0 else { return nil }
        defer { try? h.close() }
        var sum = SHA256(); withUnsafeBytes(of: size.littleEndian) { sum.update(bufferPointer: $0) }
        let whole: UInt64 = 4 << 20, part: UInt64 = 64 << 10
        let spots: [UInt64] = size <= whole ? [0] : [0, size / 3, size / 3 * 2, size - part], n = Int(size <= whole ? size : part)
        for at in spots {
            guard (try? h.seek(toOffset: at)) != nil, let d = try? h.read(upToCount: n) else { return nil }
            sum.update(data: d)
        }
        return sum.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// 이 파일의 편집 정보. 복사한 파일은 원래 파일의 것을 함께 본다.
    static func find(_ url: URL) -> Tie? { lock.withLock { look(url)?.tie } }
    /// 적을 자리. 없으면 만들고, 복사한 파일이면 따로 떼어 원래 파일의 것을 건드리지 않는다.
    static func make(_ url: URL) throws -> Tie {
        try lock.withLock {
            let fm = FileManager.default
            if let l = look(url) {
                guard l.copied else { return l.tie }
                let t = Tie(folder: folder.appendingPathComponent(UUID().uuidString, isDirectory: true), card: .init(path: l.path, print: l.tie.card.print, bookmark: mark(url), raw: l.tie.card.raw, from: l.tie.card.from, shot: l.tie.card.shot))
                try fm.copyItem(at: l.tie.folder, to: t.folder)
                try save(t); return t
            }
            guard let p = print(url) else { throw CaptureError(L("파일을 읽을 수 없습니다.")) }
            return try start(url, p)
        }
    }
    /// 내용을 고쳐 쓴 파일을 다시 알아보게 한다.
    static func renew(_ t: Tie?, _ url: URL) {
        lock.withLock {
            guard var t, let p = print(url) else { return }
            t.card.print = p; t.card.path = url.real.path; t.card.bookmark = mark(url)
            try? save(t)
        }
    }
    static func setRaw(_ name: String, _ url: URL) throws { try lock.withLock { var t = try make(url); t.card.raw = name; try save(t) } }
    /// 다른 Mac에서 온 편집 정보를 심는다.
    static func plant(_ url: URL, pack: String, raw: String?, _ fill: (Tie) throws -> Void) throws {
        try lock.withLock {
            guard let p = print(url) else { throw CaptureError(L("파일을 읽을 수 없습니다.")) }
            var t = try start(url, p); t.card.pack = pack; t.card.raw = raw
            do { try fill(t); try save(t) } catch { try? FileManager.default.removeItem(at: t.folder); known[t.folder.lastPathComponent] = nil; throw error }
        }
    }
    static func planted(_ pack: String) -> URL? {
        all().first { $0.card.pack == pack && print(URL(fileURLWithPath: $0.card.path)) == $0.card.print }.map { URL(fileURLWithPath: $0.card.path) }
    }
    static func change(_ t: Tie, _ run: (inout Tie.Card) -> Void) throws {
        try lock.withLock { var t = known[t.folder.lastPathComponent] ?? t; run(&t.card); try save(t) }
    }
    static func all() -> [Tie] { lock.withLock { scan(); return Array(known.values) } }

    /// 버릴 때 함께 버릴 것. 복사한 파일이 아직 쓰는 것은 남긴다.
    static func leaving(_ urls: [URL]) -> [URL] {
        lock.withLock {
            let own = urls.compactMap(look).filter { !$0.copied }.map(\.tie), ids = Set(own.map(\.folder.lastPathComponent))
            let held = Set(all().filter { !ids.contains($0.folder.lastPathComponent) }.compactMap(\.card.raw))
            let raws = Set(own.compactMap(\.card.raw)).subtracting(held).map { RawStore.folder.appendingPathComponent($0, isDirectory: true) }
            return own.map(\.folder) + raws.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    // MARK: 찾기

    private static func look(_ url: URL) -> (tie: Tie, copied: Bool, path: String)? {
        let path = url.real.path
        // 클라우드에만 있는 파일은 읽으면 통째로 내려받게 되므로 자리로 찾는다.
        if Vault.isAway(url) { scan(); return known.values.first { $0.card.path == path }.map { ($0, false, path) } }
        guard let p = print(url) else { return nil }
        scan()
        let same = known.values.filter { $0.card.print == p }.sorted { $0.folder.path < $1.folder.path }
        if let t = same.first(where: { $0.card.path == path }) { return (t, false, path) }
        // 원래 자리에 같은 파일이 없으면 이 파일이 옮겨 온 것이다.
        if var t = same.first(where: { let u = URL(fileURLWithPath: $0.card.path); return !Vault.isAway(u) && print(u) != p }) {
            t.card.path = path; t.card.bookmark = mark(url); t.card.gone = nil
            try? save(t)
            return (t, false, path)
        }
        if let t = same.first { return (t, true, path) }
        return inherit(url, p).map { ($0, false, path) }
    }
    /// 0.22까지는 이미지의 편집 정보를 파일 이름으로 찾고, 동영상의 것은 파일에 붙여 두었다. 한 번 읽으면 이쪽으로 옮긴다.
    private static func inherit(_ url: URL, _ p: String) -> Tie? {
        let fm = FileManager.default
        if let side = Project.sidecar(for: url), fm.fileExists(atPath: side.path) {
            guard let t = try? start(url, p) else { return nil }
            if (try? fm.moveItem(at: side, to: t.image)) == nil { try? fm.removeItem(at: t.folder); known[t.folder.lastPathComponent] = nil; return nil }
            return t
        }
        let work = tag(url, "zoom"), clicks = tag(url, "clicks"), raw = tag(url, "raw").flatMap { UUID(uuidString: String(decoding: $0, as: UTF8.self))?.uuidString }
        guard work != nil || clicks != nil || raw != nil, var t = try? start(url, p) else { return nil }
        try? work?.write(to: t.work, options: .atomic); try? clicks?.write(to: t.clicks, options: .atomic)
        t.card.raw = raw; try? save(t)
        return t
    }
    private static func tag(_ url: URL, _ name: String) -> Data? {
        let name = "io.github.dqdq4197.peeko." + name, n = getxattr(url.path, name, nil, 0, 0, 0)
        guard n > 0 else { return nil }
        var d = Data(count: n)
        return d.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, n, 0, 0) } == n ? d : nil
    }

    private static func start(_ url: URL, _ p: String) throws -> Tie {
        let t = Tie(folder: folder.appendingPathComponent(UUID().uuidString, isDirectory: true), card: .init(path: url.real.path, print: p, bookmark: mark(url)))
        try FileManager.default.createDirectory(at: t.folder, withIntermediateDirectories: true)
        try save(t); return t
    }
    private static func save(_ t: Tie) throws {
        try JSONEncoder().encode(t.card).write(to: t.folder.appendingPathComponent("tie.json"), options: .atomic)
        known[t.folder.lastPathComponent] = t
    }
    static func mark(_ url: URL) -> Data? { try? url.bookmarkData(options: .minimalBookmark) }
    /// 폴더가 바뀌었을 때만 다시 읽는다. 휴지통에서 되돌린 것도 여기서 알아챈다.
    private static func scan() {
        let fm = FileManager.default, now = (try? fm.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
        guard now != seen || now == nil else { return }
        seen = now
        var next: [String: Tie] = [:]
        for d in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let id = d.lastPathComponent
            if let t = known[id] { next[id] = t; continue }
            guard UUID(uuidString: id) != nil, let data = try? Data(contentsOf: d.appendingPathComponent("tie.json")), let c = try? JSONDecoder().decode(Tie.Card.self, from: data) else { continue }
            next[id] = Tie(folder: d, card: c)
        }
        known = next
    }

    // MARK: 정리

    /// 옮긴 파일을 따라가고, 파일이 지워진 지 오래된 편집 정보를 지운다. 가리기 전의 원본이 끝없이 남지 않게 한다.
    static func tidy(_ media: URL = Vault.inside, now: Date = Date()) {
        let fm = FileManager.default
        // 예전 방식의 편집 정보를 이름이 바뀌기 전에 이어 둔다.
        for f in (try? fm.contentsOfDirectory(at: media, includingPropertiesForKeys: nil)) ?? [] where ["png", "mov"].contains(f.pathExtension) { _ = find(f) }
        for t in all() {
            lock.withLock {
                guard var t = known[t.folder.lastPathComponent], !fm.fileExists(atPath: t.card.path) else {
                    if var t = known[t.folder.lastPathComponent], t.card.gone != nil { t.card.gone = nil; try? save(t) }
                    return
                }
                var stale = false
                if let b = t.card.bookmark, let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale), fm.fileExists(atPath: u.path) {
                    // 휴지통에 있으면 되돌릴 수 있으므로 자리는 그대로 둔다.
                    if !u.path.contains("/.Trash") { t.card.path = u.real.path; t.card.bookmark = mark(u) }
                    t.card.gone = nil; try? save(t); return
                }
                // 디스크가 빠졌거나 폴더가 통째로 없으면 지운 것인지 알 수 없다.
                guard fm.fileExists(atPath: (t.card.path as NSString).deletingLastPathComponent) else { return }
                guard let since = t.card.gone else { t.card.gone = now; try? save(t); return }
                guard now.timeIntervalSince(since) > wait else { return }
                try? fm.removeItem(at: t.folder); known[t.folder.lastPathComponent] = nil
            }
        }
    }
}
