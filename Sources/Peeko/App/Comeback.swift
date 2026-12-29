import AppKit

/// 새 버전을 켜거나 권한을 적용하느라 앱이 스스로 다시 켜질 때, 열려 있던 편집 창을 보던 그대로 다시 연다.
/// 사용자가 끈 때는 열지 않는다. 저장하지 않은 이미지만 지금처럼 남긴다(Draft).
@MainActor
enum Comeback {
    /// 편집 창 하나.
    struct Card: Codable, Equatable {
        /// 연 파일과 그때 파일이 바뀐 날.
        var path: String?, stamp: Date?
        /// 창의 자리. 전체 화면이었으면 없다. small은 Dock에 내려 둔 창.
        var frame: CGRect?, small = false
        /// 이미지의 편집을 남겨 둔 이름.
        var draft: String?
        /// 영상의 재생 위치와 고른 화질. flat이면 합쳐진 영상으로 보고 있었다.
        var time: Double?, quality: String?, pace: Int?, flat: Bool?
        var isFilm: Bool { time != nil }
    }
    /// 앞에 있던 창부터 적는다. active는 다시 켜질 때 Peeko를 쓰고 있었는지.
    struct Book: Codable { var pid = getpid(), active = true, cards: [Card] = [] }

    /// 곧 다시 켜진다.
    static var due = false
    static var file: URL { Library.home.appendingPathComponent("windows.json") }
    private static func read() -> Book? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Book.self, from: $0) } }

    /// 열린 창을 적는다.
    static func save() {
        let cards = (AnnotateWindow.front.map { ($0.depth, $0.card()) } + MovieEditor.front.map { ($0.depth, $0.card()) }).sorted { $0.0 < $1.0 }.map(\.1)
        guard !cards.isEmpty else { drop(); return }
        do {
            try FileManager.default.createDirectory(at: Library.home, withIntermediateDirectories: true)
            try JSONEncoder().encode(Book(active: NSApp.isActive, cards: cards)).write(to: file, options: .atomic)
        } catch { NSLog("열린 창을 적지 못했습니다: %@", error.localizedDescription) }
    }
    static func drop() { try? FileManager.default.removeItem(at: file) }
    /// 앱이 꺼지기 바로 전.
    static func leave() {
        if due { save() }
        MovieNote.flush(); AnnotateWindow.keepAll()
    }

    /// 켜질 때 한 번 부른다. 열지 못한 파일을 돌려준다.
    @discardableResult
    static func restore(alive: (Int32) -> Bool = Rescue.isRunning) async -> [URL] {
        var book = read()
        if let old = book?.pid, alive(old) {
            // 권한을 적용할 때는 앞의 앱이 꺼지기 전에 새 앱이 켜진다. 다 적고 꺼질 때까지 기다린다.
            var on = true, n = 0
            while on, n < 100 { await Moment.pass(100); n += 1; on = alive(old) }
            book = on ? nil : read()
        }
        // 여는 것 때문에 꺼지더라도 되풀이하지 않게 먼저 치운다.
        if book != nil { drop() }
        var left = Draft.left(alive: alive), lost: [URL] = []
        let known = Set((book?.cards ?? []).compactMap(\.draft))
        let other = left.filter { !known.contains($0.place.lastPathComponent) }
        left.removeAll { !known.contains($0.place.lastPathComponent) }
        // 다시 켜지지 못해 남은 것 가운데 저장한 것과 같은 것은 잃을 것이 없다.
        for d in other where d.clean { try? FileManager.default.removeItem(at: d.place) }
        AnnotateWindow.reopen(other.filter { !$0.clean })
        guard let book else { return [] }
        // 뒤에 있던 것부터 열어 겹친 차례를 지킨다. 쓰던 앱에서 끌어오지 않게, 맨 앞의 창만 앞으로 부른다.
        for (i, c) in book.cards.enumerated().reversed() {
            let how: AppWindows.Arrival = c.small ? .dock : i == 0 && book.active ? .front : .behind, url = c.path.map(URL.init(fileURLWithPath:))
            if let d = left.first(where: { $0.place.lastPathComponent == c.draft }) { AnnotateWindow.reopen(d, c, how); continue }
            guard let url else { continue }
            let ok = FileManager.default.fileExists(atPath: url.path) ? c.isFilm ? await MovieEditor.reopen(url, c, how) : AnnotateWindow.reopen(url, c, how) : false
            if !ok { lost.append(url) }
        }
        // 창이 그대로 돌아온 것은 알리지 않는다. 돌아오지 못한 것만 알린다.
        if let u = lost.last { HUD.show(lost.count == 1 ? "다시 열지 못했습니다: \(u.lastPathComponent)" : "파일 \(lost.count)개를 다시 열지 못했습니다") }
        return lost
    }

    /// 적어 둔 자리에 놓는다. 그 모니터가 없어졌으면 옮기지 않는다.
    static func place(_ w: NSWindow, _ c: Card) {
        if let f = c.frame, let r = WindowSeat.frame(f.size, .init(corner: CGPoint(x: f.minX, y: f.maxY)), WindowSeat.areas) { w.setFrame(r, display: false) }
    }
    static func frame(_ w: NSWindow, _ room: PanelRoom) -> CGRect? { w.styleMask.contains(.fullScreen) ? nil : room.own }
}
