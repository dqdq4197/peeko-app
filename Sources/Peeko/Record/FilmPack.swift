import Foundation

/// 이어서 편집할 수 있는 동영상 파일(.peeko). 원본과 편집 정보, 음악과 목소리를 한 파일에 담아 다른 Mac에서도 그대로 연다.
/// 머리말 뒤에 파일들을 차례로 이어 붙인 것이라, 몇 GB여도 메모리에 올리지 않고 쓰고 읽는다.
enum FilmPack {
    struct Part: Codable, Equatable { var name: String, size: Int64 }
    struct Head: Codable { var version = 1; var id: UUID; var title: String; var parts: [Part] }
    private static let magic = Data("peeko.film\n".utf8), chunk = 4 << 20, longest = 4 << 20
    static let broken = CaptureError(L("파일이 손상되었거나 다 받아지지 않았습니다."))

    static func isFilm(_ url: URL) -> Bool {
        guard Project.opens(url), let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: magic.count)) == magic
    }

    // MARK: 담기

    /// 담을 파일들. 원본은 편집에 쓰는 것만 고른다.
    /// film은 이어서 고치고 있는 완성본. 있으면 그 편집을 담는다.
    static func parts(_ movie: URL, film: URL? = nil) -> [(name: String, file: URL)] {
        MovieNote.flush()
        let ext = movie.pathExtension.lowercased(), fm = FileManager.default
        var out = [("movie." + (films.contains(ext) ? ext : "mov"), movie)]
        let own = Ties.find(movie)
        guard let t = film.map(Ties.find) ?? own else { return out }
        // 지금 편집에서 뺀 목소리나 영상은 담지 않는다.
        let at = film == nil ? t.work : t.current, now = MovieNote.written(at)
        out.append(("work.json", at)); if let own { out.append(("clicks.json", own.clicks)) }
        if let r = RawStore.find(movie) {
            // 아직 줄이지 못한 원본은 큰 것과 이어 받은 것을 함께 담는다.
            let screens = r.screen == r.small ? [r.small] : [r.wide, r.tail]
            out += (screens + [r.pointer, r.face, r.faceLook]).map { ("raw/" + $0.lastPathComponent, $0) }
        }
        // 이어 붙인 영상은 저마다의 원본, 누른 곳과 함께 담는다.
        for n in Set((now.map { MovieNote.joined($0) } ?? []).filter(Joined.valid)).sorted() {
            let f = Joined.url(n), id = String(n.prefix(32)); out.append(("join/" + n, f))
            if let t = Ties.find(f) { out.append(("join/\(id)/clicks.json", t.clicks)) }
            if let r = RawStore.find(f) { out += ((r.screen == r.small ? [r.small] : [r.wide, r.tail]) + [r.pointer, r.face, r.faceLook]).map { ("join/\(id)/" + $0.lastPathComponent, $0) } }
        }
        out += Set((now.map { MovieNote.songs($0) } ?? []).filter(MusicStore.valid)).sorted().map { ("music/" + $0, MusicStore.url($0)) }
        // 배경 사진은 다른 Mac에 없으므로 함께 담는다.
        if let p = now?.stage?.picture.flatMap({ PictureStore.place($0, or: [t, own].compactMap { $0?.picture }) }) { out.append(("picture.jpg", p)) }
        return out.filter { fm.fileExists(atPath: $0.1.path) }.map { (name: $0.0, file: $0.1) }
    }
    static func size(_ movie: URL, film: URL? = nil) -> Int64 { parts(movie, film: film).reduce(0) { $0 + length($1.file) } }
    private static func length(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int64) ?? 0 }

    /// 다 쓴 뒤에만 제 이름을 붙인다. 도중에 그만두면 남기지 않는다.
    static func write(_ movie: URL, film: URL? = nil, to url: URL, tell: (Double) -> Void = { _ in }) throws {
        let fm = FileManager.default
        // 이어 붙인 영상을 모르는 옛 Peeko는 열지 않는다. 앞부분만 열리면 편집이 사라진 것처럼 보인다.
        let all = parts(movie, film: film), head = Head(version: all.contains { $0.name.hasPrefix("join/") } ? 2 : 1, id: UUID(), title: movie.deletingPathExtension().lastPathComponent, parts: all.map { Part(name: $0.name, size: length($0.file)) })
        let json = try JSONEncoder().encode(head), total = max(1, head.parts.reduce(0) { $0 + $1.size })
        if let free = DiskRoom.free(at: url), free < total + 200_000_000 { throw CaptureError(L("저장 공간이 모자랍니다. \(DiskRoom.text(total))가 필요합니다.")) }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).peeko-part")
        fm.createFile(atPath: temp.path, contents: nil)
        do {
            let h = try FileHandle(forWritingTo: temp); defer { try? h.close() }
            try h.write(contentsOf: magic); try h.write(contentsOf: withUnsafeBytes(of: UInt64(json.count).bigEndian) { Data($0) }); try h.write(contentsOf: json)
            var done: Int64 = 0
            for (i, p) in all.enumerated() {
                let from = try FileHandle(forReadingFrom: p.file); defer { try? from.close() }
                try copy(from, h, head.parts[i].size) { done += $0; tell(Double(done) / Double(total)) }
            }
            try h.close()
            if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) } else { try fm.moveItem(at: temp, to: url) }
        } catch { try? fm.removeItem(at: temp); throw error }
    }
    private static func copy(_ from: FileHandle, _ to: FileHandle, _ size: Int64, _ tell: (Int64) -> Void) throws {
        var left = size
        while left > 0 {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let d = try from.read(upToCount: Int(min(left, Int64(chunk)))), !d.isEmpty else { throw broken }
                try to.write(contentsOf: d); left -= Int64(d.count); tell(Int64(d.count))
            }
        }
    }

    // MARK: 열기

    /// 꺼내는 동안 쓰는 곳. 보관함과 같은 디스크라 다 꺼낸 뒤에는 이름만 바꾼다.
    private static var inbox: URL { Ties.folder.deletingLastPathComponent().appendingPathComponent("incoming", isDirectory: true) }
    /// 꺼내다 꺼진 것과 건네려고 만들었던 파일을 치운다. 몇 GB씩 되기도 한다.
    static func tidy(now: Date = Date()) {
        let fm = FileManager.default
        for d in [inbox, Sharer.outbox] {
            for f in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                if let t = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(t) > 86_400 { try? fm.removeItem(at: f) }
            }
        }
    }

    private static let films = ["mov", "mp4", "m4v"], raws = ["wide.mov", "tail.mov", "screen.mov", "pointer.plist", "face.mov", "face.plist"]
    /// 파일에 적힌 이름을 그대로 믿지 않는다. 우리가 담는 이름만 받는다.
    static func allows(_ n: String) -> Bool {
        if ["work.json", "clicks.json", "picture.jpg"].contains(n) || films.contains(where: { n == "movie." + $0 }) { return true }
        if n.hasPrefix("raw/") { return raws.contains(String(n.dropFirst(4))) }
        if n.hasPrefix("join/") {
            let p = n.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            return p.count == 1 && Joined.valid(p[0]) || p.count == 2 && Joined.valid(p[0] + ".mov") && (p[1] == "clicks.json" || raws.contains(p[1]))
        }
        return n.hasPrefix("music/") && MusicStore.valid(String(n.dropFirst(6)))
    }
    static func head(_ h: FileHandle, _ url: URL) throws -> Head {
        guard try h.read(upToCount: magic.count) == magic, let n = try h.read(upToCount: 8), n.count == 8 else { throw broken }
        let size = n.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard size > 0, size <= longest, let d = try h.read(upToCount: Int(size)), d.count == Int(size), let head = try? JSONDecoder().decode(Head.self, from: d) else { throw broken }
        guard (1...2).contains(head.version) else { throw CaptureError(L("더 새로운 Peeko에서 만든 파일입니다.")) }
        var sum = Int64(magic.count + 8) + Int64(size)
        for p in head.parts {
            guard p.size >= 0, allows(p.name) else { throw broken }
            let (s, over) = sum.addingReportingOverflow(p.size); guard !over else { throw broken }; sum = s
        }
        guard sum == length(url), Set(head.parts.map(\.name)).count == head.parts.count, head.parts.filter({ $0.name.hasPrefix("movie.") }).count == 1 else { throw broken }
        return head
    }
    /// 보관함에 동영상을 꺼내 놓고 그 주소를 돌려준다. 전에 꺼낸 것이 있으면 거기서 이어 편집한다.
    static func open(_ url: URL, into media: URL = Library.folder, tell: (Double) -> Void = { _ in }) throws -> URL {
        let h = try FileHandle(forReadingFrom: url), fm = FileManager.default; defer { try? h.close() }
        let head = try head(h, url)
        if let had = Ties.planted(head.id.uuidString) { return had }
        let total = max(1, head.parts.reduce(0) { $0 + $1.size })
        if let free = DiskRoom.free(at: media.appendingPathComponent("x")), free < total + 200_000_000 { throw CaptureError(L("저장 공간이 모자랍니다. \(DiskRoom.text(total))가 필요합니다.")) }
        let box = inbox.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: box) }
        let joins = head.parts.map(\.name).filter { $0.hasPrefix("join/") }
        for d in Set(["raw", "music", "join"] + joins.compactMap { let p = $0.split(separator: "/"); return p.count == 3 ? "join/" + p[1] : nil }) { try fm.createDirectory(at: box.appendingPathComponent(d), withIntermediateDirectories: true) }
        var done: Int64 = 0
        for p in head.parts {
            let file = box.appendingPathComponent(p.name); fm.createFile(atPath: file.path, contents: nil)
            let out = try FileHandle(forWritingTo: file); defer { try? out.close() }
            try copy(h, out, p.size) { done += $0; tell(Double(done) / Double(total)) }
        }
        func has(_ n: String) -> URL? { head.parts.contains { $0.name == n } ? box.appendingPathComponent(n) : nil }
        // 이름은 내용으로 정한 것이므로, 다시 셈해서 다르면 받지 않는다.
        for p in head.parts where p.name.hasPrefix("music/") { _ = try? MusicStore.add(box.appendingPathComponent(p.name), keep: false) }
        for n in joins where n.split(separator: "/").count == 2 {
            let f = box.appendingPathComponent(n), id = String(n.dropFirst(5).prefix(32))
            guard let made = try? Joined.add(f), "join/" + made == n, Ties.find(Joined.url(made)) == nil else { continue }
            let to = Joined.url(made); var r: RawStore.Raw?
            if has("join/\(id)/pointer.plist") != nil {
                let new = try RawStore.make(); r = new
                for k in raws { if let f = has("join/\(id)/" + k) { try fm.moveItem(at: f, to: new.folder.appendingPathComponent(k)) } }
            }
            if let r { try Ties.setRaw(r.folder.lastPathComponent, to); RawSlim.shrink(r) }
            if let c = has("join/\(id)/clicks.json"), let d = try? Data(contentsOf: c), let all = try? JSONDecoder().decode([ClickSpot].self, from: d) { MovieNote.setClicks(all, to) }
        }
        var raw: RawStore.Raw?
        if has("raw/pointer.plist") != nil {
            let r = try RawStore.make(); raw = r
            for n in raws { if let f = has("raw/" + n) { try fm.moveItem(at: f, to: r.folder.appendingPathComponent(n)) } }
        }
        let title = head.title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let movie = Library.unique(media.appendingPathComponent(title.isEmpty ? "Peeko" : String(title.prefix(100))).appendingPathExtension("mov"))
        do {
            try fm.moveItem(at: box.appendingPathComponent(head.parts.first { $0.name.hasPrefix("movie.") }!.name), to: movie)
            try Ties.plant(movie, pack: head.id.uuidString, raw: raw?.folder.lastPathComponent) { t in
                for (n, to) in [("work.json", t.work), ("clicks.json", t.clicks), ("picture.jpg", t.picture)] { if let f = has(n) { try fm.moveItem(at: f, to: to) } }
            }
            Vault.claim(movie)
        } catch { if let raw { RawStore.drop(raw) }; try? fm.removeItem(at: movie); throw error }
        if let raw { RawSlim.shrink(raw) }
        return movie
    }
}
