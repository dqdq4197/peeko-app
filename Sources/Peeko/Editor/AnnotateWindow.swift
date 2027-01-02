import AppKit
import SwiftUI

@MainActor
final class AnnotateWindow: NSObject, NSWindowDelegate {
    private static var open: Set<AnnotateWindow> = []
    static let narrowest: CGFloat = 1040
    /// 앞에 있는 것부터의 편집기 창. 에이전트가 고를 때 쓴다.
    static var front: [AnnotateWindow] {
        let order = NSApp.orderedWindows
        return open.sorted { (order.firstIndex(of: $0.window) ?? .max, $0.tag) < (order.firstIndex(of: $1.window) ?? .max, $1.tag) }
    }
    private static var count = 0
    let tag: String = { count += 1; return "d\(count)" }()
    var title: String { window.title }
    var depth: Int { NSApp.orderedWindows.firstIndex(of: window) ?? .max }
    var desk: AgentDesk { AgentDesk(editor: editor) }
    func keep() -> URL? { export() }
    /// 연 파일. 붙여넣은 것처럼 파일이 없으면 없다.
    private var source: URL?
    /// 열 때의 파일. 그 뒤에 내용이 바뀐 파일을 다시 열면 새 창으로 연다.
    private var stamp: Date?
    private static func stamp(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    /// 이 파일을 이미 열어 둔 창.
    static func holding(_ url: URL) -> AnnotateWindow? { open.first { $0.source?.standardizedFileURL == url.standardizedFileURL && $0.stamp == stamp(url) } }
    let window: NSWindow
    private let editor: Editor
    private let canvas: CanvasView, sharer: Sharer
    private let room = PanelRoom(), bar = TitleBar()
    private var seat: WindowSeat?
    /// 마지막으로 저장한 모습. 저장한 적 없이 되살린 것이면 없다.
    private var saved: Drawing?
    /// 파일을 열었을 때의 모습. 그대로면 파일만 다시 열어도 같다.
    private var first: Drawing?
    private var draft: Draft!
    private lazy var original = Project.png(editor.renderer.base)

    private static func add(_ w: AnnotateWindow, _ url: URL) { w.source = url; w.stamp = stamp(url); open.insert(w) }
    @discardableResult
    static func open(_ url: URL, _ card: Comeback.Card? = nil, _ how: AppWindows.Arrival = .front) -> Bool {
        if FilmPack.isFilm(url) { MovieEditor.unpack(url); return true }
        if let w = holding(url) { AppWindows.present(w.window); return true }
        // 전에 편집해서 저장한 것이면 표시를 고칠 수 있는 상태로 연다.
        let side = Ties.find(url).flatMap { $0.hasImage ? $0.image : nil }
        if let file = Project.opens(url) ? url : side {
            do {
                let p = try Project.load(file)
                add(AnnotateWindow(image: p.image, scale: p.scale, title: url.lastPathComponent, drawing: p.drawing, fresh: p.untouched && !Library.isFramed(url), card: card, how: how), url)
                return true
            } catch where side == nil {
                HUD.show(L("프로젝트를 열 수 없습니다: \((error as? CaptureError)?.localizedDescription ?? L("Peeko 파일이 아니거나 손상되었습니다"))"))
                return false
            } catch { HUD.show(L("편집 정보를 읽지 못해 이미지만 엽니다")) }
        }
        guard let (image, scale) = Library.loadImage(url) else { HUD.show(L("이미지를 열 수 없습니다")); return false }
        add(AnnotateWindow(image: image, scale: scale, title: url.lastPathComponent, fresh: !Library.isFramed(url), card: card, how: how), url)
        return true
    }

    /// 앱이 꺼질 때 저장하지 않은 편집을 다시 연다.
    static func reopen(_ left: [Draft.Left]? = nil) {
        let n = (left ?? Draft.left()).filter { reopen($0) != nil }.count
        if n > 0 { HUD.show(n == 1 ? L("편집하던 이미지를 이어서 엽니다") : L("편집하던 이미지 \(n)개를 이어서 엽니다")) }
    }
    @discardableResult
    static func reopen(_ d: Draft.Left, _ card: Comeback.Card? = nil, _ how: AppWindows.Arrival = .front) -> AnnotateWindow? {
        guard let p = try? Draft.load(d.place) else { return nil }
        let w = AnnotateWindow(image: p.image, scale: p.scale, title: d.title, drawing: p.drawing, draft: d, card: card, how: how)
        // 그사이 바뀌지 않은 파일이면 그 파일의 창이다.
        if let u = card?.path.map(URL.init(fileURLWithPath:)), let s = card?.stamp, s == stamp(u) { w.source = u; w.stamp = s }
        open.insert(w)
        return w
    }
    /// 고치지 않은 창은 파일을 다시 연다.
    static func reopen(_ url: URL, _ card: Comeback.Card, _ how: AppWindows.Arrival) -> AnnotateWindow? { holding(url) ?? (open(url, card, how) ? holding(url) : nil) }
    func forward() { AppWindows.present(window) }
    /// 다시 켜질 때 그대로 열 수 있게 적는다. 파일만으로 되살릴 수 없으면 그림과 편집을 남긴다.
    func card() -> Comeback.Card {
        settle()
        var c = Comeback.Card(title: title, path: source?.path, stamp: stamp, frame: Comeback.frame(window, room), small: window.isMiniaturized)
        if source == nil || first != editor.drawing || stamp != source.flatMap(Self.stamp) { draft.keep(all: true); c.draft = draft.place.lastPathComponent }
        return c
    }
    /// 앱을 끄기 전에 쓰던 글까지 남긴다.
    static func keepAll() { for w in open { w.settle(); w.draft.leave() }; Draft.leaving = true; Draft.flush() }

    private init(image: CGImage, scale: CGFloat, title: String, drawing: Drawing = Drawing(), fresh: Bool = false, draft left: Draft.Left? = nil, card: Comeback.Card? = nil, how: AppWindows.Arrival = .front) {
        editor = Editor(image: image, scale: scale, defaults: Editor.store)
        editor.drawing = drawing
        // 처음 여는 이미지에는 정해 둔 배경을 입힌다. 직접 바꾼 것이 아니므로 닫을 때 저장할지 묻지 않는다.
        if fresh, let auto = editor.presets.auto { editor.drawing.stage = auto.stage }
        saved = left?.clean != false ? editor.drawing : nil; first = left == nil ? editor.drawing : nil
        if drawing.marks.contains(where: { $0.tool != .pointer }) { editor.tool = .select }
        canvas = CanvasView(editor: editor)
        sharer = Sharer(exporter: editor.exporter)
        let e = editor, name = (title as NSString).deletingPathExtension
        let desk = WindowSeat.desk, need = { let s = e.renderer.outputRect(e.drawing).size; return CGSize(width: s.width / scale, height: s.height / scale) }
        window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.opening(need(), in: desk.size, kept: WindowSeat.kept(Self.seatKey, Editor.store).size)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        sharer.editable = { [weak self] in
            self?.settle()
            guard let png = self?.original else { return nil }
            return Sharer.temp(name, Project.ext) { try Project(scale: e.scale, png: png, drawing: e.drawing).write(to: $0) }
        }
        draft = Draft(editor, title: title, at: left?.place, clean: left?.clean == true) { [weak self] in $0 == self?.saved }
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: Self.narrowest, height: 440)
        bar.attach(window, content: EditorView(
            editor: editor, canvas: canvas,
            copy: { [weak self] in self?.copy() }, save: { [weak self] in self?.save() },
            pin: { [weak self] in self?.pin() }, saveProject: { [weak self] in self?.saveProject() },
            saveAs: { [weak self] in self?.saveAs() }, printOut: { [weak self] in self?.printOut() }, openExport: { [weak self] in self?.openExport() }, room: room, bar: bar, sharer: sharer))
        sharer.window = window
        sharer.frame = { [weak self] in self?.canvas.screenFrame ?? .zero }
        // 보낸 것은 복사하거나 저장한 것처럼 캡처 기록에 남는다.
        sharer.shared = { [weak self] in _ = self?.export() }
        room.window = window
        room.canvas = canvas
        seat = WindowSeat(window, room, Self.seatKey, Editor.store, on: desk) { Self.roomy(need()) }
        if let card { Comeback.place(window, card) }
        AppWindows.present(window, how)
        // 스테이지 매니저를 켠 Mac에서는 처음 띄울 때 화면 안으로 들인다. 뜬 뒤에는 그대로 둔다.
        if let card, how != .dock { Comeback.place(window, card) }
        window.makeFirstResponder(canvas)
    }

    static let seatKey = "imageWindow"
    /// 이미지를 줄이지 않고 다 보여 주는 창의 크기.
    static func roomy(_ image: CGSize) -> CGSize { CGSize(width: image.width + 60, height: image.height + 160) }
    /// 이미지가 다 보이는 크기로 연다. 화면이 작아도 도구가 다 들어가는 폭은 지킨다. 큰 이미지는 직접 정한 크기까지, 정한 적이 없으면 화면의 85%까지만 커진다.
    static func opening(_ image: CGSize, in screen: CGSize, kept: CGSize?) -> CGSize {
        let need = roomy(image), k = kept ?? .zero
        let most = CGSize(width: k.width > 0 ? k.width : screen.width * 0.85, height: k.height > 0 ? k.height : screen.height * 0.85)
        return CGSize(width: min(screen.width, max(narrowest, min(most.width, need.width))), height: min(screen.height, max(440, min(most.height, max(520, need.height)))))
    }

    /// 열려 있는 이미지들.
    static var files: [URL] { open.compactMap(\.source) }
    /// aside면 고른 폴더 대신 Peeko 안에 둔다.
    private func export(aside: Bool = false) -> URL? {
        settle()
        guard let image = editor.renderer.export(editor.drawing) else { HUD.show(L("내보내기에 실패했습니다")); return nil }
        let url = aside ? Library.unique(Vault.inside.appendingPathComponent(Library.freshName).appendingPathExtension("png")) : Library.newURL("png")
        do { try Library.writePNG(image, to: url, scale: editor.scale) }
        catch { HUD.show(error.localizedDescription); return nil }
        saved = editor.drawing; draft.clear()
        if editor.drawing != Drawing(), let png = original {
            do { try Project(scale: editor.scale, png: png, drawing: editor.drawing).write(to: Ties.make(url).image) }
            catch { NSLog("편집 정보를 저장하지 못했습니다: %@", error.localizedDescription) }
        }
        if let source, source != url, !Project.opens(source) { try? Ties.link(url, from: source) }
        return url
    }
    /// 쓰던 글과 맞추던 자르기를 그림에 넣는다.
    func settle() { canvas.commitText(); editor.settleCrop() }
    private func saveProject() {
        settle()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Project.type]
        panel.nameFieldStringValue = (window.title as NSString).deletingPathExtension + ".peeko"
        panel.message = L("모자이크나 자르기로 가린 부분도 원본 그대로 들어갑니다. 다른 사람에게는 PNG로 보내세요.")
        guard AppWindows.ask(panel) == .OK, let url = panel.url else { return }
        do {
            guard let png = original else { throw CaptureError(L("원본 이미지를 담지 못했습니다.")) }
            try Project(scale: editor.scale, png: png, drawing: editor.drawing).write(to: url)
            saved = editor.drawing; draft.clear()
            HUD.show(L("프로젝트를 저장했습니다"))
        } catch { HUD.show(L("프로젝트 저장 실패: \(error.localizedDescription)")) }
    }
    /// 이미지를 복사하면서 고른 표시도 담아 둔다. 다른 앱에는 이미지가, 다른 편집기 창에는 표시가 들어간다.
    private func copy() {
        let picked = editor.pickedMarks
        guard let u = export() else { return }
        Library.copyToPasteboard(u)
        let n = MarkClip.put(picked, from: editor, on: .general)
        HUD.show(n > 0 ? L("이미지와 표시 \(n)개를 복사했습니다") : L("복사했습니다"))
    }
    private func save() {
        // 보관함에는 고른 형식의 한 벌만 보이게 하고, 다시 고칠 때 쓸 PNG는 Peeko 안에 둔다.
        let other = editor.exporter.summary != nil
        guard let u = export(aside: Vault.isSet && other) else { return }
        Ties.keep(u)
        if Vault.isSet, !other { HUD.show(L("보관함에 저장했습니다")); return }
        do {
            guard let (data, note) = encoded(u) else { throw CaptureError(L("이미지를 만들지 못했습니다.")) }
            try Library.put { try data.write(to: Library.unique(Library.shelf.appendingPathComponent(u.deletingPathExtension().lastPathComponent).appendingPathExtension(editor.exporter.options.format.ext)), options: .atomic) }
            HUD.show(L("\(Library.shelfName)에 저장했습니다\(note)"))
        } catch { Library.failed(error) }
    }
    /// 고른 형식과 크기로 바꾼 파일 내용. 기본값이면 보관한 PNG를 그대로 쓴다.
    private func encoded(_ u: URL) -> (Data, String)? {
        let e = editor.exporter
        guard let s = e.summary else { return (try? Data(contentsOf: u)).map { ($0, "") } }
        guard let image = Library.loadImage(u)?.image, let d = e.options.encode(image, scale: editor.scale, width: e.width.map { min($0, image.width) }) else { return nil }
        return (d, " · \(s), \(Exporter.bytes(d.count))")
    }
    private func openExport() {
        settle()
        editor.exporter.open(editor.renderer.export(editor.drawing), scale: editor.scale, name: (window.title as NSString).deletingPathExtension)
    }
    private func saveAs() {
        settle()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [editor.exporter.options.format.type]
        panel.nameFieldStringValue = (window.title as NSString).deletingPathExtension + "." + editor.exporter.options.format.ext
        guard AppWindows.ask(panel) == .OK, let url = panel.url, let u = export() else { return }
        Ties.keep(u)
        do {
            guard let (data, note) = encoded(u) else { throw CaptureError(L("이미지를 만들지 못했습니다.")) }
            try data.write(to: url, options: .atomic)
            HUD.show(L("저장했습니다\(note)"))
        } catch { HUD.show(error.localizedDescription) }
    }
    private func printOut() {
        settle()
        guard let image = editor.renderer.export(editor.drawing) else { HUD.show(L("인쇄할 이미지를 만들지 못했습니다")); return }
        PrintSheet.operation(image, scale: editor.scale, title: (window.title as NSString).deletingPathExtension).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
    private func pin() { if let u = export() { PinWindow.show(u) } }

    var isSaved: Bool { editor.drawing == saved }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        settle()
        guard !isSaved else { return true }
        let alert = NSAlert()
        alert.messageText = L("편집한 내용을 저장할까요?")
        alert.addButton(withTitle: L("저장"))
        alert.addButton(withTitle: L("취소"))
        alert.addButton(withTitle: L("저장 안 함"))
        switch AppWindows.ask(alert) {
        case .alertFirstButtonReturn: save(); return editor.drawing == saved
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func windowWillClose(_ notification: Notification) {
        bar.detach(); draft.end(); seat?.end()
        Self.open.remove(self)
        AppWindows.closed(window)
    }
}
