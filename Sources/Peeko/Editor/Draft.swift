import AppKit
import Combine

/// 저장하지 않은 이미지 편집을 고칠 때마다 남겨 둔다. 앱이 꺼졌다 켜지면 하던 데서 이어 간다.
/// 원본 그림은 처음 고칠 때 한 번만 적고, 그 뒤로는 표시만 다시 적는다.
@MainActor
final class Draft {
    struct Card: Codable {
        var title: String, pid: Int32, tries = 0
        /// 저장한 것과 같은 모습. 앱이 스스로 다시 켜질 때만 이런 것도 남긴다.
        var clean: Bool?
    }
    typealias Left = (place: URL, title: String, clean: Bool)
    nonisolated(unsafe) static var folder: URL = Library.home.appendingPathComponent("drafts", isDirectory: true)
    /// 손을 멈춘 뒤 적기까지.
    static let pause = 0.6
    private nonisolated static let pen = DispatchQueue(label: "peeko.draft", qos: .utility)

    let place: URL
    private let editor: Editor, title: String, settled: (Drawing) -> Bool
    private var watch: AnyCancellable?, wait: Task<Void, Never>?, written: Drawing?, based = false, ended = false, clean: Bool

    /// settled는 저장해 둔 것과 같은지 알려 준다. 같으면 남길 것이 없다.
    init(_ editor: Editor, title: String, at place: URL? = nil, clean: Bool = false, settled: @escaping (Drawing) -> Bool) {
        self.editor = editor; self.title = title; self.settled = settled; self.clean = clean
        self.place = place ?? Self.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        if place != nil {
            based = true
            // 열고도 잠시 멀쩡하면 이것 때문에 꺼진 것이 아니다.
            Task { [weak self] in try? await Moment.wait(5); if let self, self.based { self.card(tries: 0) } }
        }
        watch = editor.objectWillChange.sink { [weak self] in self?.soon() }
    }
    private func soon() {
        guard !ended else { return }
        wait?.cancel()
        wait = Task { [weak self] in
            try? await Moment.wait(Self.pause)
            if !Task.isCancelled { self?.keep() }
        }
    }
    /// 바뀐 것이 있으면 적는다. 적는 일은 뒤에서 한다. all이면 저장한 것과 같아도 적는다.
    func keep(all: Bool = false) {
        wait?.cancel()
        let d = editor.drawing
        guard !ended, d != written else { return }
        let same = settled(d)
        if same, !all { clear(); return }
        written = d
        let turned = clean != same; clean = same
        let first = !based, p = Project(scale: editor.scale, png: Data(), drawing: d), base = editor.renderer.base, place = place
        based = true
        if first || turned { card(tries: 0) }
        Self.pen.async {
            do {
                if first {
                    guard let png = Project.png(base) else { throw CaptureError(L("원본 이미지를 담지 못했습니다.")) }
                    try png.write(to: place.appendingPathComponent("base.png"), options: .atomic)
                }
                try p.write(to: place.appendingPathComponent("drawing.plist"))
            } catch { NSLog("편집하던 것을 남기지 못했습니다: %@", error.localizedDescription) }
        }
    }
    /// 앱이 제대로 꺼지고 있다. 이것 때문에 꺼진 것이 아니므로 열어 본 횟수를 지운다.
    func leave() { keep(); if based, !ended { card(tries: 0) } }
    private func card(tries: Int) {
        let c = Card(title: title, pid: getpid(), tries: tries, clean: clean), place = place
        Self.pen.async { Self.write(c, place) }
    }
    private nonisolated static func write(_ c: Card, _ place: URL) {
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try? JSONEncoder().encode(c).write(to: place.appendingPathComponent("draft.json"), options: .atomic)
    }
    /// 저장했거나 처음으로 되돌렸다.
    func clear() {
        wait?.cancel(); written = nil
        guard based else { return }
        based = false
        let place = place
        Self.pen.async { try? FileManager.default.removeItem(at: place) }
    }
    /// 앱이 꺼지는 중인지. macOS는 끈다고 알린 뒤에 열린 창을 모두 닫는다. 그것을 사용자가 닫은 것으로 보면 방금 남긴 것을 지우게 된다.
    static var leaving = false
    /// 창을 닫았다.
    func end() { if !Self.leaving { clear() }; ended = true; watch = nil }
    static func flush() { pen.sync {} }

    /// 앱이 꺼질 때 남은 것들. 다른 Peeko가 편집하고 있는 것은 뺀다. 두 번 열다가 꺼졌으면 그것 때문일 수 있으므로 더 열지 않고 휴지통으로 옮긴다.
    static func left(alive: (Int32) -> Bool = Rescue.isRunning) -> [Left] {
        flush()
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }.compactMap { place in
            guard UUID(uuidString: place.lastPathComponent) != nil, let d = try? Data(contentsOf: place.appendingPathComponent("draft.json")), var c = try? JSONDecoder().decode(Card.self, from: d), !alive(c.pid) else { return nil }
            guard fm.fileExists(atPath: place.appendingPathComponent("drawing.plist").path), fm.fileExists(atPath: place.appendingPathComponent("base.png").path) else { try? fm.removeItem(at: place); return nil }
            guard c.tries < 2 else { try? Trash.put(place); return nil }
            c.tries += 1; c.pid = getpid(); write(c, place)
            return (place, c.title, c.clean == true)
        }
    }
    static func load(_ place: URL) throws -> (image: CGImage, scale: CGFloat, drawing: Drawing, untouched: Bool) {
        try Project.load(place.appendingPathComponent("drawing.plist"), base: Data(contentsOf: place.appendingPathComponent("base.png")))
    }
}
