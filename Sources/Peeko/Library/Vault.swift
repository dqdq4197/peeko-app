import AppKit
import UniformTypeIdentifiers

/// 찍은 것을 두는 곳. 폴더를 고르면 거기에 바로 PNG와 MOV로 생기고, 고르지 않으면 Peeko 안에 둔다.
/// 고른 폴더에는 다른 파일도 있을 수 있으므로, Peeko가 만든 것을 적어 두고 그것만 보여 주고 정리한다. 파일에는 아무것도 붙이지 않는다.
enum Vault {
    /// 이름을 바꿔도 알아보도록 파일 번호와 만든 때를 함께 적는다.
    struct Made: Codable, Equatable { var at: Date; var node: UInt64?; var born: Double? }
    struct Place: Codable { var path: String; var mark: Data?; var made: [String: Made] = [:] }
    private struct Book: Codable {
        var place: Place?
        /// 전에 고른 폴더. 다시 고르면 거기에 있던 것을 알아본다.
        var past: [Place] = []
        /// 보관함으로 옮길 것. 디스크가 빠진 동안 찍은 것과, 옮기다 만 것이 남는다.
        var waiting: [String] = []
    }

    static let changed = Notification.Name("peeko.vault")
    /// 앱이 쓰는 폴더. 점검할 때만 바꾼다.
    static var home = Library.home { didSet { lock.withLock { read = nil; seen = nil } } }
    /// 폴더를 고르지 않았을 때 두는 곳.
    static var inside: URL {
        let u = home.appendingPathComponent("media", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        return u.real
    }
    private static let lock = NSRecursiveLock()
    private static var read: Book?, seen: (at: TimeInterval, url: URL?)?
    private static var file: URL { home.appendingPathComponent("vault.json") }
    private static var book: Book {
        get {
            if let read { return read }
            let b = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Book.self, from: $0) } ?? Book()
            read = b; return b
        }
        set {
            read = newValue
            do { try JSONEncoder().encode(newValue).write(to: file, options: .atomic) } catch { NSLog("보관함 설정을 적지 못했습니다: %@", error.localizedDescription) }
        }
    }
    private static func tell() { DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) } }

    // MARK: 어디에 둘지

    static var chosen: String? { lock.withLock { book.place?.path } }
    static var isSet: Bool { lock.withLock { book.place != nil } }
    /// 지금 새 파일을 둘 곳. 고른 폴더가 없으면 Peeko 안이다.
    static var folder: URL { spot() ?? inside }
    /// 고른 폴더. 디스크가 빠졌거나 폴더가 없으면 없다.
    static func spot(fresh: Bool = false) -> URL? {
        lock.withLock {
            guard let p = book.place else { return nil }
            let now = ProcessInfo.processInfo.systemUptime
            if !fresh, let seen, now - seen.at < 2 { return seen.url }
            let u = reach(p); seen = (now, u)
            return u
        }
    }
    private static func usable(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue && FileManager.default.isWritableFile(atPath: path)
    }
    private static func reach(_ p: Place) -> URL? {
        if usable(p.path) { return URL(fileURLWithPath: p.path, isDirectory: true).real }
        // 폴더의 이름을 바꾸거나 옮겼으면 따라간다. 휴지통에 넣은 것은 버린 것으로 본다.
        var stale = false
        guard let m = p.mark, let u = try? URL(resolvingBookmarkData: m, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale).real, !u.path.contains("/.Trash"), usable(u.path) else { return nil }
        book.place?.path = u.path; book.place?.mark = mark(u); tell()
        return u
    }
    private static func mark(_ u: URL) -> Data? { try? u.bookmarkData(options: .minimalBookmark) }
    /// 디스크를 꽂거나 뺐을 때 다시 살핀다.
    static func look() { lock.withLock { seen = nil }; tell() }

    // MARK: Peeko가 만든 것

    private struct Face { var node: UInt64, born: Double }
    private static func face(_ path: String) -> Face? {
        var s = stat(); guard lstat(path, &s) == 0 else { return nil }
        return Face(node: UInt64(s.st_ino), born: Double(s.st_birthtimespec.tv_sec) + Double(s.st_birthtimespec.tv_nsec) / 1e9)
    }
    /// 클라우드에만 있고 이 Mac에는 아직 내려받지 않은 파일. 읽으면 내려받기가 시작된다.
    static func isAway(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 && s.st_flags & UInt32(SF_DATALESS) != 0 }

    /// 새로 만들 파일을 적어 둔다.
    @discardableResult static func claim(_ url: URL, at: Date = Date()) -> URL {
        lock.withLock {
            guard let s = spot(), url.deletingLastPathComponent().path == s.path else {
                // 고른 폴더가 없는 동안에는 Peeko 안에 두었다가 옮긴다.
                if book.place != nil, url.deletingLastPathComponent().path == inside.path, !book.waiting.contains(url.path) { book.waiting.append(url.path); tell() }
                return url
            }
            var made = book.place!.made
            // 바로 앞에 만든 것들의 파일 번호를 적는다. 만들기 전에는 알 수 없다.
            for (n, m) in made where m.node == nil { if let f = face(s.appendingPathComponent(n).path) { made[n]?.node = f.node; made[n]?.born = f.born } }
            made[url.lastPathComponent] = Made(at: at)
            book.place!.made = made
            return url
        }
    }
    /// 고른 폴더의 파일 가운데 Peeko가 만든 것만 고른다. 다른 폴더의 것은 그대로 돌려준다.
    static func ours(_ files: [URL], in folder: URL) -> [URL] {
        lock.withLock {
            guard let s = spot(), folder.path == s.path, s.path != inside.path, var made = book.place?.made else { return files }
            let was = made
            var byNode: [UInt64: String] = [:]
            for (n, m) in made { if let i = m.node { byNode[i] = n } }
            let out = files.filter { u in
                let n = u.lastPathComponent
                guard let f = face(u.path) else { return false }
                if let m = made[n] {
                    if m.node != f.node || m.born != f.born { made[n]?.node = f.node; made[n]?.born = f.born }
                    return true
                }
                // Finder에서 이름을 바꾼 것.
                guard let old = byNode[f.node], let m = made[old], m.born == f.born else { return false }
                if face(s.appendingPathComponent(old).path)?.node != f.node { made[old] = nil }
                made[n] = m; return true
            }
            if made != was { book.place?.made = made }
            return out
        }
    }
    static func owns(_ url: URL) -> Bool {
        let d = url.deletingLastPathComponent().real
        return d.path == inside.path || !ours([url], in: d).isEmpty && d.path == spot()?.path
    }
    static let kinds: Set = ["png", "mov", "gif"]
    /// 보관함과 Peeko 안에 있는 모든 캡처.
    static func items() -> [URL] {
        var out: [URL] = []
        for d in Set([folder, inside]) {
            let all = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
            out += ours(all.filter { kinds.contains($0.pathExtension) }, in: d)
        }
        return out
    }

    // MARK: 바꾸기

    /// 보관함을 바꾼다. url이 없으면 Peeko 안으로 돌아간다. bringing이면 지금까지의 것도 옮기도록 적어 둔다.
    static func choose(_ url: URL?, bringing: Bool) throws {
        try lock.withLock {
            let to = url?.real, had = bringing ? items().map(\.path) : []
            if let to {
                guard usable(to.path) else { throw CaptureError("이 폴더에는 저장할 수 없습니다. 다른 폴더를 골라 주세요.") }
                guard to.path == inside.path || !(to.path + "/").hasPrefix(home.real.path + "/") else { throw CaptureError("Peeko가 쓰는 폴더는 고를 수 없습니다.") }
            }
            var b = book
            if let p = b.place { b.past.removeAll { $0.path == p.path }; b.past.append(p) }
            if let to, to.path != inside.path {
                var p = b.past.first { $0.path == to.path } ?? Place(path: to.path)
                p.mark = mark(to); b.place = p; b.past.removeAll { $0.path == to.path }
            } else { b.place = nil }
            let end = b.place?.path ?? inside.path
            b.waiting = (b.waiting + had.filter { !b.waiting.contains($0) }).filter { ($0 as NSString).deletingLastPathComponent != end }
            book = b; seen = nil
        }
        tell()
    }

    // MARK: 옮기기

    static var waiting: [String] { lock.withLock { book.waiting } }
    struct Moved { var done = 0, busy = 0, failed: String? }
    /// 옮길 것을 하나씩 옮긴다. 도중에 멈춰도 원래 파일은 제자리에 온전히 남고, 다음에 이어서 옮긴다.
    static func settle(busy: @Sendable (URL) async -> Bool = { _ in false }, tell progress: @Sendable (Double) -> Void = { _ in }) async -> Moved {
        var out = Moved(); let all = waiting, fm = FileManager.default
        guard !all.isEmpty, !isSet || spot(fresh: true) != nil else { return out }
        for (i, path) in all.enumerated() {
            let from = URL(fileURLWithPath: path), to = folder
            if from.deletingLastPathComponent().path == to.path { drop(path); continue }
            // 지운 것은 잊고, 디스크가 빠진 것은 남겨 둔다.
            guard fm.fileExists(atPath: path) else { if fm.fileExists(atPath: from.deletingLastPathComponent().path) { drop(path) }; continue }
            if await busy(from) { out.busy += 1; continue }
            do { try carry(from, to); drop(path); out.done += 1 } catch { out.failed = (error as? CaptureError)?.localizedDescription ?? error.localizedDescription; break }
            progress(Double(i + 1) / Double(all.count))
        }
        if out.done > 0 { tell() }
        return out
    }
    private static func drop(_ path: String) { lock.withLock { var b = book; b.waiting.removeAll { $0 == path }; book = b } }
    /// 원래 것을 지우기 전에 두 파일을 처음부터 끝까지 읽어 견준다. 옮긴 것은 디스크에 다 쓰게 한 뒤에 읽는다.
    static func same(_ a: URL, _ b: URL) -> Bool {
        guard let x = try? FileHandle(forReadingFrom: a), let y = try? FileHandle(forUpdating: b) else { return false }
        defer { try? x.close(); try? y.close() }
        // 네트워크 폴더처럼 끝까지 쓰라는 말을 모르는 곳에는 보통 방법으로 시킨다.
        guard fcntl(y.fileDescriptor, F_FULLFSYNC) == 0 || fsync(y.fileDescriptor) == 0 else { return false }
        // 방금 쓴 것은 메모리에 남아 있어 그대로 읽으면 디스크를 보지 않는다. 남은 것을 버리게 하고 읽는다.
        let size = Int((try? y.seekToEnd()) ?? 0)
        if size > 0, let m = mmap(nil, size, PROT_READ, MAP_SHARED, y.fileDescriptor, 0), m != MAP_FAILED { msync(m, size, MS_INVALIDATE); munmap(m, size) }
        guard (try? y.seek(toOffset: 0)) != nil else { return false }
        _ = fcntl(x.fileDescriptor, F_NOCACHE, 1); _ = fcntl(y.fileDescriptor, F_NOCACHE, 1)
        while true {
            let more: Bool? = autoreleasepool {
                do {
                    let p = try x.read(upToCount: 4 << 20) ?? Data(), q = try y.read(upToCount: 4 << 20) ?? Data()
                    return p == q ? !p.isEmpty : nil
                } catch { return nil }
            }
            guard let more else { return false }
            if !more { return true }
        }
    }
    private static func carry(_ from: URL, _ folder: URL) throws {
        let fm = FileManager.default, size = ((try fm.attributesOfItem(atPath: from.path))[.size] as? Int64) ?? 0, born = try from.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date()
        // 이름이 바뀌기 전에 편집 정보를 이어 둔다.
        _ = Ties.find(from)
        let to = Library.unique(folder.appendingPathComponent(from.lastPathComponent))
        if rename(from.path, to.path) != 0 {
            // 다른 디스크로는 다 옮긴 뒤에 이름을 붙이고, 그다음에 원래 것을 지운다.
            if let free = DiskRoom.free(at: to), free < size + 4_000_000 { throw CaptureError("보관함에 공간이 모자랍니다.") }
            let temp = folder.appendingPathComponent(".\(UUID().uuidString).peeko-part")
            do {
                try fm.copyItem(at: from, to: temp)
                guard same(from, temp) else { throw CaptureError("파일이 온전히 옮겨지지 않았습니다.") }
                try fm.moveItem(at: temp, to: to)
            } catch { try? fm.removeItem(at: temp); throw error }
            try fm.removeItem(at: from)
        }
        claim(to, at: born)
        _ = Ties.find(to)
    }

    // MARK: 저장 공간과 정리

    struct Room: Equatable { var movies: Int64 = 0, images: Int64 = 0, sources: Int64 = 0; var total: Int64 { movies + images + sources } }
    /// 동영상과 이미지, 그리고 다시 고칠 때 쓰는 원본이 차지하는 공간.
    static func room() -> Room {
        var r = Room()
        func size(_ u: URL) -> Int64 { Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        for u in items() { if u.pathExtension == "mov" { r.movies += size(u) } else { r.images += size(u) } }
        for d in ["notes", "originals", "music", "drafts", "projects"] {
            for case let u as URL in FileManager.default.enumerator(at: home.appendingPathComponent(d), includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) ?? .init() { r.sources += size(u) }
        }
        return r
    }
    /// 찍기만 하고 저장하지 않은 것 가운데 만들거나 고친 지 days일이 지난 것. 저장한 것과 완성본, 완성본의 원본은 아무리 오래되어도 고르지 않는다.
    static func old(_ days: Int, now: Date = Date()) -> [URL] {
        guard days > 0 else { return [] }
        let line = now.addingTimeInterval(-Double(days) * 86_400)
        func when(_ u: URL) -> Date? { try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let sources = Ties.sources()
        func saved(_ u: URL, _ t: Tie?) -> Bool {
            if t?.card.from != nil || t?.card.kept == true || t?.card.pack != nil || !sources.isEmpty && Ties.stamp(u).map(sources.contains) == true { return true }
            switch u.pathExtension {
            // 영상에서 만든 것이라 찍은 그대로가 아니다.
            case "gif": return true
            // 전에 저장한 완성본에는 적힌 것이 없다. 녹화한 그대로인 것이 확실할 때만 고른다.
            case "mov": return t?.isTaken != true
            // 고쳐서 저장한 이미지에는 고친 것이 적혀 있다. 포인터만 따로 둔 캡처는 찍은 그대로다.
            default: return t?.hasImage == true && !Project.isUntouched(t!.image)
            }
        }
        return items().filter { u in
            guard let v = try? u.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]), let born = v.creationDate, let last = v.contentModificationDate, max(born, last) < line else { return false }
            let tie = Ties.find(u)
            if saved(u, tie) { return false }
            // 동영상은 고쳐도 파일이 그대로이므로 편집 정보를 본다.
            guard let t = tie else { return true }
            return [t.work, t.image].compactMap(when).allSatisfy { $0 < line }
        }
    }
    /// 휴지통으로 옮긴다. 편집 정보와 가리기 전 원본도 함께 옮긴다.
    static func trash(_ urls: [URL]) -> Int {
        let fm = FileManager.default; var n = 0
        for u in urls {
            let sides = Ties.leaving([u])
            guard (try? fm.trashItem(at: u, resultingItemURL: nil)) != nil else { continue }
            n += 1; for s in sides { try? fm.trashItem(at: s, resultingItemURL: nil) }
        }
        return n
    }
}

/// 설정 화면에 보일 상태와, 옮기고 정리하는 때를 맡는다.
@MainActor
final class VaultKeeper: ObservableObject {
    static let shared = VaultKeeper()
    @Published private(set) var version = 0
    /// 옮기는 중이면 0~1.
    @Published private(set) var moving: Double?
    @Published private(set) var trouble: String?
    @Published private(set) var room: Vault.Room?
    private var again: Task<Void, Never>?, timer: Timer?, watch: [Any] = []

    /// 앱을 켤 때 한 번 부른다.
    func start() {
        let c = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            watch.append(c.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Vault.look(); VaultKeeper.shared.settle() } })
        }
        settle(); clean()
        timer = .scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in MainActor.assumeIsolated { VaultKeeper.shared.clean() } }
    }
    init() {
        watch.append(NotificationCenter.default.addObserver(forName: Vault.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.version += 1; HistoryWindow.follow(); self?.warn() } })
    }
    private var warned = false
    /// 고른 폴더가 없어 다른 곳에 두기 시작했을 때 한 번만 알린다.
    private func warn() {
        guard Vault.isSet, Vault.spot() == nil else { warned = false; return }
        guard !warned, !Vault.waiting.isEmpty else { return }
        warned = true; HUD.show("보관함 폴더를 찾을 수 없어 기본 폴더에 두었습니다")
    }
    /// 쓰고 있는 파일은 옮기거나 버리지 않는다.
    static func busy(_ u: URL) -> Bool {
        let p = u.real.path
        return (MovieEditor.using + AnnotateWindow.files + PinWindow.pins.map(\.url) + QuickAccess.shared.cards.map(\.url) + [Recorder.current?.url].compactMap { $0 }).contains { $0.real.path == p }
    }

    func settle() {
        guard moving == nil, !Vault.waiting.isEmpty else { return }
        moving = 0; trouble = nil; again?.cancel()
        Task {
            let r = await Task.detached(priority: .utility) {
                await Vault.settle(busy: { u in await MainActor.run { Self.busy(u) } }) { p in Task { @MainActor in if VaultKeeper.shared.moving != nil { VaultKeeper.shared.moving = p } } }
            }.value
            moving = nil; trouble = r.failed; measure()
            if r.done > 0 { HUD.show("\(r.done)개를 보관함으로 옮겼습니다") }
            // 쓰고 있던 것은 다 쓴 뒤에 옮긴다.
            if r.busy > 0 { again = Task { try? await Moment.wait(30); if !Task.isCancelled { self.settle() } } }
        }
    }
    func measure() { Task { room = await Task.detached(priority: .utility) { Vault.room() }.value } }

    static var days: Int { UserDefaults.standard.integer(forKey: Pref.tidyDays) }
    /// 오래된 것을 찾는다. 쓰고 있는 것은 뺀다.
    static func old(_ days: Int) async -> [URL] { await Task.detached(priority: .utility) { Vault.old(days) }.value.filter { !busy($0) } }
    func clean() {
        guard Self.days > 0 else { return }
        Task {
            let list = await Self.old(Self.days); guard !list.isEmpty else { return }
            let n = await Task.detached(priority: .utility) { Vault.trash(list) }.value
            if n > 0 { HUD.show("오래된 캡처 \(n)개를 휴지통으로 옮겼습니다"); measure() }
        }
    }

    // MARK: 고르기

    func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "여기에 두기"; p.message = "찍거나 녹화한 것을 둘 폴더를 고르세요. iCloud Drive나 외장 디스크도 됩니다."
        p.directoryURL = Vault.isSet ? Vault.folder : nil
        let done = { (r: NSApplication.ModalResponse) in if r == .OK, let u = p.url { Task { @MainActor in self.change(to: u) } } }
        if let w = Self.front { p.beginSheetModal(for: w, completionHandler: done) } else { done(p.runModal()) }
    }
    /// 설정 창에 붙여 띄운다. 창이 없으면 따로 띄운다.
    private static var front: NSWindow? { NSApp.keyWindow.flatMap { $0.isVisible && $0.attachedSheet == nil && !($0 is NSPanel) ? $0 : nil } }
    static func ask(_ a: NSAlert) async -> NSApplication.ModalResponse {
        if let w = front { return await a.beginSheetModal(for: w) }
        return a.runModal()
    }
    func change(to u: URL?) {
        guard (u ?? Vault.inside).real.path != Vault.folder.path || u == nil && Vault.isSet else { return }
        Task { await turn(u) }
    }
    private func turn(_ u: URL?) async {
        let n = Vault.items().count, was = Vault.isSet
        var bring = false
        if n > 0 {
            let a = NSAlert()
            a.messageText = "지금까지의 캡처 \(n)개도 옮길까요?"
            a.informativeText = was ? "옮기지 않으면 지금 폴더에 그대로 남고, 캡처 기록에서는 보이지 않습니다." : "옮기지 않아도 캡처 기록에는 함께 보입니다."
            a.addButton(withTitle: "옮기기"); a.addButton(withTitle: "그대로 두기"); a.addButton(withTitle: "취소")
            switch await Self.ask(a) { case .alertFirstButtonReturn: bring = true; case .alertSecondButtonReturn: break; default: return }
        }
        do { try Vault.choose(u, bringing: bring); trouble = nil; settle(); measure() } catch { HUD.show(error.localizedDescription) }
    }
}
