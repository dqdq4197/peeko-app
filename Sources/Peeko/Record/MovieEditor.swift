import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 동영상의 앞뒤를 자르고 용량을 줄이는 창.
@MainActor
final class MovieEditor: NSObject, NSWindowDelegate {
    /// 연 파일마다 창 하나. 완성본을 이어서 고치는 창은 원본이 아니라 완성본의 것이다.
    private(set) static var open: [URL: MovieEditor] = [:]
    /// 창이 쓰고 있는 파일들. 완성본을 고치는 동안에는 원본도 쓴다.
    static var using: [URL] { open.flatMap { [$0.key, $0.value.model.url] } }
    static let narrowest: CGFloat = 720
    static let types: [UTType] = [.quickTimeMovie, .mpeg4Movie] + (UTType(filenameExtension: "m4v").map { [$0] } ?? [])
    static func canOpen(_ url: URL) -> Bool { ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) }

    /// 앞에 있는 것부터의 편집기 창. 에이전트가 고를 때 쓴다.
    static var front: [MovieEditor] {
        let order = NSApp.orderedWindows
        return open.values.sorted { (order.firstIndex(of: $0.window) ?? .max, $0.tag) < (order.firstIndex(of: $1.window) ?? .max, $1.tag) }
    }
    private static var count = 0
    let tag: String = { count += 1; return "v\(count)" }()
    var title: String { window.title }
    var depth: Int { NSApp.orderedWindows.firstIndex(of: window) ?? .max }
    let window: NSWindow
    private(set) var model: MovieModel
    private let key: URL
    private let bar = TitleBar(), room = PanelRoom()
    private var seat: WindowSeat?

    /// 열렸을 때만 opened를 부른다. 완성본은 저장할 때의 편집을 이어 간다. flat이면 합쳐진 영상으로 연다.
    static func open(_ url: URL, flat: Bool? = nil, opened: @escaping () -> Void = {}) {
        if let e = open[url] { AppWindows.present(e.window); opened(); if let flat { Task { await e.turn(flat: flat) } }; return }
        Task {
            guard let model = await load(url, flat: flat ?? false) else { HUD.show(L("동영상을 열 수 없습니다")); return }
            // 읽는 동안 같은 파일을 한 번 더 열었을 수 있다.
            if let e = open[url] { model.close(); AppWindows.present(e.window) } else { open[url] = MovieEditor(model, url) }
            opened()
        }
    }
    /// 다시 켜지기 전에 보던 곳에서 연다. 보던 그대로면 알리지 않고, 그사이 원본이 없어졌으면 알린다.
    static func reopen(_ url: URL, _ card: Comeback.Card, _ how: AppWindows.Arrival) async -> MovieEditor? {
        if let e = open[url] { return e }
        guard let m = await load(url, flat: card.flat == true) else { return nil }
        if let e = open[url] { m.close(); return e }
        m.noticed = card.flat == false && m.turn == .lost
        if let q = card.quality.flatMap(MovieExport.Quality.init(saved:)) { m.quality = q; m.pace = card.pace }
        let e = MovieEditor(m, url, card, how); open[url] = e
        if let t = card.time, t > 0 { m.seek(t) }
        return e
    }
    func forward() { AppWindows.present(window) }
    func card() -> Comeback.Card {
        model.hold()
        return Comeback.Card(title: title, path: key.path, frame: Comeback.frame(window, room), small: window.isMiniaturized, time: model.time, quality: model.quality.rawValue, pace: model.pace,
                             flat: model.turn == .plain ? nil : model.film == nil)
    }
    /// 완성본이면 원본과 저장할 때의 편집으로, 아니면 그 파일을 읽는다.
    static func load(_ url: URL, flat: Bool) async -> MovieModel? {
        let origin = await Task.detached(priority: .userInitiated) { Ties.origin(url) }.value
        if !flat, case .here(let source) = origin, let m = await MovieModel.load(source, film: url) { m.noticed = m.tells; return m }
        guard let m = await MovieModel.load(url) else { return nil }
        m.turn = origin == .none ? .plain : flat && origin != .lost ? .flat : .lost
        m.noticed = m.tells
        return m
    }

    // MARK: 완성본과 편집 오가기

    /// 창은 그대로 두고 내용만 바꾼다. 고치던 것은 저마다 적혀 있어 다시 돌아와도 남아 있다.
    func turn(flat: Bool) async {
        guard model.film != nil && flat || model.film == nil && model.turn != .plain && !flat, model.progress == nil, model.take == nil, !turning else { return }
        turning = true; defer { turning = false }
        let old = model
        old.hold(); old.stopPlaying(); MovieNote.flush()
        guard let next = await Self.load(key, flat: flat) else { HUD.show(L("동영상을 열 수 없습니다")); return }
        // 읽는 동안 창을 닫았거나 저장을 시작했을 수 있다.
        guard Self.open[key] === self, old.progress == nil, old.take == nil else { next.close(); return }
        // 그사이 원본이 없어졌으면 하던 것을 그대로 두고 까닭을 알린다.
        guard flat || next.film != nil else { next.close(); old.turn = .lost; old.noticed = true; return }
        // 직접 고른 것이라 알리지 않는다.
        next.noticed = false
        room.restore(); window.contentMinSize.width = Self.narrowest
        bar.detach(); model = next; fill(); old.close()
    }
    private var turning = false
    /// 옮긴 원본을 고르게 한다.
    private func seek() {
        let p = NSOpenPanel()
        p.allowedContentTypes = Self.types; p.prompt = L("이 원본으로 편집")
        p.message = L("'\(MovieModel.title(key))'을 만든 원본 영상을 고르세요. 이름을 바꿨어도 알아봅니다.")
        p.beginSheetModal(for: window) { [weak self] r in if r == .OK, let u = p.url { Task { @MainActor in await self?.adopt(u) } } }
    }
    /// 만든 원본이 맞으면 편집을 되살리고, 아니면 까닭을 알린다.
    @discardableResult func adopt(_ source: URL, ask: Bool = true) async -> Bool {
        let film = key
        if await Task.detached(priority: .userInitiated, operation: { Ties.adopt(source, for: film) }).value { await turn(flat: false); return true }
        guard ask else { return false }
        let a = NSAlert(); a.messageText = L("이 영상의 원본이 아닙니다")
        a.informativeText = L("'\(source.lastPathComponent)'은 '\(film.lastPathComponent)'을 만들 때 쓴 영상과 내용이 다릅니다. 다른 영상에 편집을 입히면 어긋나므로 받지 않았습니다.")
        a.addButton(withTitle: L("다시 고르기")); a.addButton(withTitle: L("취소"))
        if await a.beginSheetModal(for: window) == .alertFirstButtonReturn { seek() }
        return false
    }

    /// 이어서 편집할 파일을 보관함에 꺼내 연다.
    static func unpack(_ url: URL) {
        if ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 300_000_000 { HUD.show(L("편집할 동영상을 꺼내고 있습니다")) }
        Task {
            do { open(try await Task.detached(priority: .userInitiated) { try FilmPack.open(url) }.value) }
            catch { HUD.show(L("열 수 없습니다: \((error as? CaptureError)?.localizedDescription ?? error.localizedDescription)")) }
        }
    }

    /// 창에 지금 모델을 채운다.
    private func fill() {
        bar.attach(window, content: MovieEditorView(model: model, bar: bar, room: room))
        model.sharer.window = window; model.sharer.frame = { [weak window] in window.map { $0.convertToScreen($0.contentView?.frame ?? .zero) } ?? .zero }
        model.turned = { [weak self] in
            guard let self else { return }
            if self.model.turn == .lost { self.seek() } else { Task { await self.turn(flat: self.model.film != nil) } }
        }
    }
    private init(_ model: MovieModel, _ key: URL, _ card: Comeback.Card? = nil, _ how: AppWindows.Arrival = .front) {
        self.model = model; self.key = key
        let desk = WindowSeat.desk, first = Self.opening(model.frameSize, in: desk.size, kept: Self.kept)
        window = NSWindow(contentRect: CGRect(origin: .zero, size: first),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = key.lastPathComponent
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: Self.narrowest, height: 380)
        fill()
        room.window = window; room.wider = PanelSize.width
        seat = WindowSeat(window, room, Self.keptKey, MovieModel.defaults, on: desk)
        if let card { Comeback.place(window, card) }
        AppWindows.present(window, how)
        // 스테이지 매니저를 켠 Mac에서는 처음 띄울 때 화면 안으로 들인다. 뜬 뒤에는 그대로 둔다.
        if let card, how != .dock { Comeback.place(window, card) }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] e in
            guard let window, e.window === window else { return e }
            let model = MainActor.assumeIsolated { self?.model }
            // 글을 쓰는 동안에는 글상자가 모두 받는다.
            if let pen = window.firstResponder as? NotePen { return pen.take(e) ? nil : e }
            if let pen = window.firstResponder as? LinePen { return pen.take(e) ? nil : e }
            if let model, MainActor.assumeIsolated({ model.take != nil }) { return MainActor.assumeIsolated { model.takeKey(Self.latin(e)) } ? nil : e }
            return MainActor.assumeIsolated { (model?.arrow(e) == true || model?.shuttleKey(e) == true || model?.noteKey(e) == true || model?.eraseKey(e) == true || model?.cropKey(e) == true) } ? nil : Self.latin(e)
        }
    }
    /// 영상 말고 창이 쓰는 높이: 위 막대, 시간 줄, 맨 아래 줄.
    static let chrome: CGFloat = 164
    /// 처음 열 때의 크기. 옆 패널이 열려도 화면을 넘지 않게 자리를 남긴다. 직접 바꾼 크기가 있으면 그대로 쓴다.
    static func opening(_ film: CGSize, in screen: CGSize, kept: CGSize?) -> CGSize {
        let top = CGSize(width: screen.width - 24, height: screen.height * 0.94)
        if let kept { return CGSize(width: min(top.width, max(narrowest, kept.width)), height: min(top.height, max(380, kept.height))) }
        let w = min(1200, top.width - SideRail.width - PanelSize.width), h = min(750, top.height - chrome), k = min(1, w / max(1, film.width), h / max(1, film.height))
        return CGSize(width: min(top.width, max(narrowest, film.width * k + SideRail.width)), height: min(top.height, max(240, film.height * k) + chrome))
    }
    private static let keptKey = "movieWindow"
    static var kept: CGSize? { WindowSeat.kept(keptKey, MovieModel.defaults).size }
    private var keys: Any?
    /// 한글 입력 상태에서도 단축키가 듣도록, 글자 대신 누른 자리로 바꿔 준다.
    nonisolated static func latin(_ e: NSEvent) -> NSEvent {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty, let c = [UInt16(11): "b", 1: "s", 4: "h", 9: "v", 35: "p", 46: "m", 3: "f", 6: "z", 8: "c", 0: "a", 17: "t", 7: "x"][e.keyCode], e.characters?.first?.isASCII == false else { return e }
        return NSEvent.keyEvent(with: .keyDown, location: e.locationInWindow, modifierFlags: e.modifierFlags, timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: e.isARepeat, keyCode: e.keyCode) ?? e
    }
    func windowWillClose(_ notification: Notification) {
        bar.detach(); seat?.end()
        if let keys { NSEvent.removeMonitor(keys) }; keys = nil
        model.close()
        Self.open[key] = nil
        AppWindows.closed(window)
    }
}

@MainActor
final class MovieModel: Observable {
    let watching = ObservationRegistrar()
    let url: URL, size: CGSize, bytes: Int
    /// 이어서 고치고 있는 완성본. 편집은 원본(url)이 아니라 여기에 적는다.
    let film: URL?
    /// 완성본을 어떻게 열었는지와, 그것을 알리고 있는지.
    @Watched var turn = FilmTurn.plain
    @Watched var noticed = false
    /// 합쳐진 영상과 편집 사이를 오간다. 창이 맡는다.
    var turned: () -> Void = {}
    func turnOver() { guard turn != .plain, progress == nil, take == nil else { return }; turned() }
    /// 완성본을 저장할 때의 편집과 화질. 그대로면 새로 만들지 않는다.
    private var asMade: (work: MovieNote.Work, quality: MovieExport.Quality, pace: Int?)?
    func note(_ w: MovieNote.Work) { MovieNote.setWork(w, film ?? url, film: film != nil); glide() }
    /// 창에 보이는 편집을 남긴다. 완성본을 새로 저장하면 고치던 것을 치우므로, 다시 열 것이면 떠나기 전에 적는다.
    func hold() { finishWriting(); if film != nil, asMade.map({ $0.work == now }) != true { keep() } }
    /// 열어 놓은 영상과, 이어 붙이려고 읽어 둔 영상들. 뺀 것도 되돌릴 수 있게 창을 닫을 때까지 둔다.
    let main: Piece
    var pieces: [String: Piece] = [:]
    /// 편집하는 원본의 짜임새. 조각과 줌, 글의 때는 모두 여기에서 잰다.
    @Watched private(set) var stock: Stock { didSet { if stock != oldValue { basis = Basis(stock, main, pieces); pacing = nil; closeups = [:]; study() } } }
    @Watched private(set) var basis: Basis
    /// 이어 붙이려고 읽고 있는 영상의 이름.
    @Watched var joining: String?
    /// 끌어 왔거나 읽고 있는 영상이 들어갈 자리. 시간 줄이 그곳을 벌려 보여 준다.
    @Watched var gate: Gate?
    /// 들어 옮기고 있는 조각과 놓일 차례. 줌과 글도 이것을 보고 함께 움직인다.
    @Watched var carry: Carry?
    /// 끌고 있는 칸, 마우스가 가리킨 자리, 가리킨 곳의 장면.
    @Watched var grasp: Grasp?
    @Watched var point: CGPoint?
    @Watched var peeking = false
    @Watched var peek: Peek?
    var dwell: Task<Void, Never>?, glimpsing: Task<Void, Never>?, sighted: Double?
    var joinWork: Task<Void, Never>?
    /// 조각을 자르거나 빠르기를 바꾸면 이은 동영상으로 새로 만든다. 재생 위치는 이은 때로 잰다.
    /// 재생은 모두 여기에 부탁한다.
    let deck: Deck
    @Watched var reel: Reel { didSet { settled.reel += 1; look(again: true) } }
    /// 남길 구간(이은 때).
    var trim: Trim { reel.window }
    /// 재생 위치(원본의 때).
    @Watched private(set) var time = 0.0 { didSet { if time != oldValue { look() } } }
    @Watched private(set) var playing = false { didSet { if playing { glances.end() } else if oldValue { finishSample(); findBeat() } } }
    /// 재생하는 빠르기(음수는 거꾸로)와, 고른 것을 되풀이하고 있는지.
    @Watched private(set) var gait = 1.0
    @Watched private(set) var looping = false
    /// 누르기 전에 화면에만 비춰 보는 것. 화면이 매번 읽어 가므로 다른 곳은 다시 그리지 않는다.
    enum Trial: Equatable { case stage(Stage), caption(CaptionLook.Style) }
    let glances = Glance<Trial>()
    /// 파일마다 고르게 뽑은 작은 그림. 순서를 바꾸거나 끼워 넣어도 다시 읽지 않는다.
    @Watched private(set) var strips: [URL: [CGImage]] = [:]
    var thumbs: [CGImage] { strips[url] ?? [] }
    @Watched var quality = MovieExport.Quality.original { didSet { if quality != oldValue { pace = nil } } }
    /// 원본에 담긴 초당 장수와, 저장할 때 따로 고른 장수. 고르지 않으면 화질에 맞춘다.
    @Watched var pace: Int?
    @Watched var gifRate = Pace.loadGIF(MovieModel.defaults) { didSet { if gifRate != oldValue { Self.defaults?.set(gifRate, forKey: Pref.gifRate) } } }
    /// GIF의 장수마다 크기를 견주고 있는지.
    @Watched var weighing = false
    /// 저장하면 얼마나 될지 어림해 둔 것.
    @Watched var guess = SizeGuess()
    /// 소리마다의 크기. 1이 녹음한 그대로다.
    @Watched var levels: [Double] { didSet { if levels != oldValue { for i in levels.indices where levels[i] > 0 { loud[i] = levels[i] }; hear() } } }
    /// 끄기 전의 크기.
    private(set) var loud: [Double]
    /// 내보내는 중이면 0~1.
    @Watched private(set) var progress: Double?
    @Watched var zoomOn = false
    @Watched var zooms: [Zoom] = [] { didSet { settled.zooms += 1; look(again: true) } }
    /// 고른 줌. 줌과 조각은 한 번에 하나만 고른다.
    @Watched var picked: UUID? { didSet { if picked != nil { alone(.zoom) } } }
    @Watched var pickedClip: UUID? { didSet { if pickedClip != nil { alone(.clip) } } }
    @Watched var pickedTune: UUID? { didSet { if pickedTune != nil { alone(.tune) } } }
    @Watched var pickedEffect: UUID? { didSet { if pickedEffect != nil { alone(.effect) } } }
    @Watched var pickedSpan: UUID? { didSet { if pickedSpan != nil { alone(.span) } } }
    @Watched var pickedNote: UUID? { didSet { if pickedNote != nil { alone(.note); if captionTab { captionTab = false } }; if let w = writing, w != pickedNote { finishWriting() } } }
    /// 영상 위에 얹은 설명 글.
    @Watched var notes: [Note] = [] { didSet { settled.notes += 1; look(again: true) } }
    /// 화살표, 상자, 스포트라이트, 가림막.
    @Watched var signs: [Sign] = [] { didSet { settled.signs += 1; look(again: true) } }
    @Watched var pickedSign: UUID? { didSet { if pickedSign != nil { alone(.sign) } } }
    /// 찾아서 가린 개인정보와, 찾고 있는 동안의 모습.
    @Watched var secrets: Secrets? { didSet { settled.signs += 1 } }
    @Watched var hunt: Hunt? { didSet { settled.signs += 1 } }
    var huntWork: Task<Void, Never>?, huntShown = 0.0
    /// 표시 패널이 개인정보를 보이고 있는지, 찾았지만 없었는지.
    @Watched var secretOpen = false
    @Watched var secretNone = false
    /// 포인터가 올라가 있어 비쳐 보이는 것과, 훑어보고 있는 장면의 차례.
    @Watched var secretOver: Int?
    @Watched var tour: Int?
    /// 이 창에서 찾은 글. 뺀 것의 이름을 보일 때만 쓰고 적어 두지 않는다.
    var secretNames: [Int: String] = [:]
    /// 마지막 찾기가 영상을 읽지 못하고 끝났는지.
    var huntFailed = false
    /// 다음에 넣을 표시.
    @Watched var signKind = Sign.Kind.arrow
    static var keptSign = Sign.Look()
    /// 시간 줄에서 끄는 동안 붙잡아 둔 줄.
    @Watched var signHeld: (id: UUID, row: Int)? { didSet { settled.rows = nil } }
    /// 스크롤을 살펴본 만큼(0~1)과, 살펴본 것이 늘어난 횟수.
    @Watched var gliding: Double?
    @Watched var glideTurn = 0
    var glideWork: Task<Void, Never>?
    @Watched private(set) var litSigns: Set<UUID> = []
    /// 말소리에서 받아 적은 자막과 그 모양.
    @Watched var captions: [Caption] = [] { didSet { settled.captions += 1; look(again: true) } }
    @Watched var captionLook = CaptionLook()
    @Watched var pickedCaption: Caption.Key? { didSet { if pickedCaption != nil { alone(.caption); captionTab = true } } }
    /// 고쳐 쓰고 있는 줄과 커서를 놓을 자리.
    @Watched var typedCaption: Caption.Key?
    var captionCaret: Int?
    /// 자막을 고치고 있는 글상자.
    weak var linePen: LinePen?
    /// 맞는지 묻고 있는 낱말.
    @Watched var askedWord: Ask?
    /// 받아 적는 동안의 모습.
    @Watched var scribing: Writing?
    var scribeWork: Task<Void, Never>?, listening: Task<Void, Never>?, captionMemo = CaptionMemo()
    @Watched var heardFiles: Set<String> = []
    @Watched var askedTrack: Int?
    /// 글 패널에서 자막을 보고 있는지.
    @Watched var captionTab = false { didSet { if captionTab != oldValue, side == .note { unfold(captionTab ? .caption : .note) } } }
    /// 지금 쓰고 있는 글과 그 글상자.
    @Watched var writing: UUID?
    weak var pen: NotePen?
    /// 글을 끌거나 고쳐 보았으면 안내를 거둔다.
    @Watched var noted = false
    /// 내 모습의 자리와 모양, 크게 보이거나 숨는 구간.
    @Watched var face = FaceWork() { didSet { look(again: true) } }
    var faceTouch: Date?
    /// 얼굴을 끌어 보았으면 안내를 거둔다.
    @Watched var seated = false
    /// 얹은 음악. 나중에 여러 소리를 담을 수 있게 목록으로 둔다.
    @Watched var tunes: [Tune] = [] { didSet { if tunes != oldValue { if let v = tune?.level, v > 0 { loudTune = v }; hear() } } }
    private(set) var loudTune = 0.6
    /// 놓은 효과음과 그 크기. 크기는 모두 함께 바뀐다.
    @Watched var effects: [Effect] = [] {
        didSet {
            guard effects != oldValue else { return }
            // 바꾸려던 것이 사라졌으면 새로 넣는 것으로 본다.
            if let id = swapping, !effects.contains(where: { $0.id == id }) { swapping = nil }
            if effects.map(\.shape) != oldValue.map(\.shape) { hear() }
        }
    }
    @Watched var effectLevel = 1.0 { didSet { if effectLevel != oldValue { if effectLevel > 0 { loudEffect = effectLevel }; hear() } } }
    private(set) var loudEffect = 1.0
    /// 입힌 목소리와 그 크기, 다듬은 소리를 쓰는지.
    @Watched var says: [Say] = [] { didSet { if says != oldValue { settled.says += 1; hear() } } }
    @Watched var sayLevel = 1.0 { didSet { if sayLevel != oldValue { if sayLevel > 0 { loudSay = sayLevel }; hear() } } }
    private(set) var loudSay = 1.0
    @Watched var polished = true
    @Watched var pickedSay: UUID? { didSet { if pickedSay != nil { alone(.say) } } }
    /// 목소리를 녹음하는 동안의 모습.
    @Watched var take: Take? { didSet { if take == nil, oldValue != nil { unfold(.say) } } }
    var recital: Recital?
    /// 읽어 둔 곡. 뺀 음악을 되돌릴 때도 쓴다.
    @Watched var songs: [String: Song]
    var settled = Placed()
    /// 앱의 설정에 적어 두는 값을 바꾼 횟수.
    @Watched var settings = 0
    /// 재생선이 지나고 있는 것들. 재생하는 동안 줄 전체를 다시 그리지 않게, 달라질 때만 바뀐다.
    @Watched private(set) var litZoom: UUID?
    @Watched private(set) var litNote: UUID?
    @Watched private(set) var litSpan: UUID?
    @Watched private(set) var litCaption: Caption.Key?
    /// 재생선에서 나눌 수 있는지.
    var splits: Bool { splittable && progress == nil && take == nil }
    @Watched private var splittable = false
    private var looks = false
    /// 고칠 때는 여러 값이 잇따라 바뀌므로, 다 바뀐 뒤에 한 번만 본다.
    private func look(again: Bool = false) {
        if again { guard !looks else { return }; looks = true; Task { [weak self] in guard let self else { return }; self.looks = false; if !self.closed { self.look() } }; return }
        let t = time
        func put<T: Equatable>(_ key: ReferenceWritableKeyPath<MovieModel, T>, _ v: T) { if self[keyPath: key] != v { self[keyPath: key] = v } }
        put(\.litZoom, zooms.first { t >= $0.start && t <= $0.end }?.id)
        put(\.litNote, notes.first { t >= $0.start && t <= $0.end }?.id)
        put(\.litSigns, Set(signs.lazy.filter { t >= $0.start && t <= $0.end }.map(\.id)))
        put(\.litSpan, face.spans.first { t >= $0.start && t <= $0.end }?.id)
        put(\.litCaption, captions.isEmpty ? nil : caption(at: reel.joined(t))?.id)
        put(\.splittable, reel.canSplit(t))
    }
    /// 끌어 왔거나 읽고 있는 음악의 이름. 들어갈 자리를 미리 보여 준다.
    @Watched var incoming: String?
    /// 끌어 온 효과음이 들어갈 자리(이은 때)와 길이. 없으면 음악이다.
    @Watched var landing: Landing?
    /// at은 가장 세게 울리는 순간이 놓일 때, lead는 그 앞의 길이다.
    struct Landing: Equatable { var at: Double, length: Double, lead = 0.0 }
    /// 한 장면의 길이. 화살표로 옮길 때 쓴다.
    private(set) var beat = 1.0 / 60
    /// 고른 것을 화살표로 마지막에 옮긴 때와 그것. 이어서 누르면 한 번에 취소된다.
    var nudged: (at: Date, id: UUID)?
    /// 시간 줄을 늘려 보는 정도와 자리.
    @Watched var reach = Reach()
    let tow = Tow()
    /// 때를 직접 옮겼는지. 재생기가 뒤늦게 알려 온 때와 가린다.
    var sought = false
    /// 늘렸을 때 더 촘촘히 읽은 그림. 바깥 열쇠는 전체를 나눈 칸의 수다.
    @Watched var closeups: [Int: [Int: CGImage]] = [:]
    var sharpening: Task<Void, Never>?
    /// 창 안에서 시간 줄의 자리.
    @Watched var strip = CGRect.zero
    /// 음악 파일을 창 위로 끌고 있는지.
    @Watched var pulling = false
    var adding: Task<Void, Never>?
    /// 말하는 동안(원본의 때).
    @Watched private(set) var speech: [Calm] = []
    /// 재생하고 있는 동영상에 깔린 소리.
    private(set) var placed: Backing?
    /// 한 번 맞춰 보았으면 끌어 보라는 안내를 거둔다.
    @Watched var aimed = false
    /// 줌 칸을 끌기 시작할 때의 재생 위치.
    var anchor: Double?
    @Watched var done: [MovieNote.Work] = []
    @Watched var undone: [MovieNote.Work] = []
    @Watched var before: MovieNote.Work?
    /// 영상 뒤의 배경과 놓는 방식.
    @Watched var stage = Stage()
    /// 남긴 곳(원본 화면의 0~1, 왼쪽 위 기준). 자르지 않았으면 nil.
    @Watched var crop: CGRect?
    /// 자르기 패널에서 고른 비율.
    @Watched var cropRatio = 0
    /// 비율을 바꿀 때 바탕으로 삼는 틀. 비율을 여러 번 바꿔도 점점 작아지지 않는다.
    var cropSeed: CGRect?
    /// 채울 때 보여 줄 곳.
    @Watched var panWork = PanWork()
    var panned: (key: PanKey, pan: Pan)?
    /// 끌 수 있다는 안내를 더 보이지 않아도 되는지.
    @Watched var slid = false
    /// 옆에 열린 패널. 한 번에 하나만 연다.
    @Watched var side: Side? {
        didSet {
            guard side != oldValue else { return }
            glances.end()
            switch side { case .crop: readCrop(); case .zoom: unfold(.zoom); case .note: unfold(captionTab ? .caption : .note); case .sign: unfold(.sign); case .face: unfold(.face); default: break }
        }
    }
    /// 다루는 줄. 줄이 많으면 이 줄만 제 높이로 보인다.
    @Watched var lane: LaneKind?
    /// 누르고 있어 아직 펼치지 않은 줄.
    @Watched var lifted: LaneKind?
    /// 줄을 모두 펼쳐 볼지.
    @Watched var roomy = MovieModel.keptRoomy
    /// 조각 패널을 직접 닫았는지.
    var hushed = false
    /// 소리 패널에서 효과음을 고르고 있는지.
    @Watched var choosing = false { didSet { if choosing { if !oldValue { shelf = nil; findBeat() } } else { swapping = nil; endSample() } } }
    /// 효과음 고르기에서 들어가 있는 묶음.
    @Watched var shelf: String?
    /// 재생선 가까이에서 일어나는 일. 어울리는 소리를 고르고, 소리를 그때에 맞춘다.
    @Watched private(set) var spotlight: Beat?
    func findBeat() { guard choosing, sample == nil else { return }; let b = beat(near: reel.joined(time)); if b != spotlight { spotlight = b } }
    /// 넣기 전에 장면과 함께 들어 보는 소리. 저장할 때처럼 영상에 얹어 재생하므로 들은 그대로 들어간다.
    private(set) var sample: Effect?
    private var sampleBack = 0.0, samples = 0
    var sampleHome: Double { sampleBack }
    /// 마지막으로 들어 보려 한 것. 늦게 읽힌 앞의 소리가 뒤늦게 울리지 않게 한다.
    var hearing = 0
    /// 소리가 가장 세게 울리는 순간을 그 장면에 맞춰 앞뒤만 한 번 재생하고, 재생선은 있던 자리로 돌려놓는다.
    func hear(_ e: Effect, with s: Song) {
        guard progress == nil, take == nil, before == nil else { return }
        let back = sample == nil ? time : sampleBack
        finishWriting(); stopPlaying()
        sampleBack = back; samples += 1; songs[e.file] = s; sample = e
        guard let p = place(e) else { endSample(); return }
        let t = trim, from = max(t.start, min(p.at, p.hit - 0.45)), to = min(t.end, max(p.hit + 0.5, min(p.at + p.length, p.hit + 2.5)))
        move(reel.source(from)); refresh(); deck.play(from: from, until: max(from + 0.1, to))
    }
    private func finishSample() { guard sample != nil else { return }; let n = samples; Task { [weak self] in if let self, self.samples == n, !self.playing { self.endSample(waiting: true) } } }
    /// 들어 보던 것을 치운다. 재생선을 직접 옮겼으면 돌려놓지 않는다.
    /// waiting이 아니면 아직 읽고 있던 소리도 울리지 않는다.
    func endSample(back: Bool = true, waiting: Bool = false) {
        if !waiting { hearing += 1 }
        guard sample != nil else { return }
        // 들어 보던 자리를 재생선으로 여기지 않게, 멈춘 뒤에 치우고 돌아와서 가까운 장면을 찾는다.
        stopPlaying(); sample = nil; samples += 1
        guard !closed, progress == nil else { return }
        refresh(); if back { move(sampleBack) }
        findBeat()
    }
    /// 다른 소리로 바꾸려고 고르는 중인 효과음.
    @Watched var swapping: UUID?
    /// 소리 패널에서 펼친 줄.
    @Watched var layer: Layer? { didSet { if let l = layer, l != oldValue { unfold(l == .voice ? .say : l == .music ? .music : .effect) } } }
    var showsBackdrop: Bool { side == .backdrop }
    /// 고친 포인터. 녹화한 그대로면 nil.
    @Watched var look: PointerLook?
    /// 부드럽게 막대를 잡고 있는 동안에는 지나간 길을 보여 준다.
    @Watched var smoothing = false
    /// 포인터에 맞춰 둔 줌.
    var pacing: (from: [Zoom], smooth: Double, to: [Zoom])?
    /// 포인터를 끌어 크기를 바꿔 보았으면 안내를 거둔다.
    @Watched var sized = false
    var lookTouch: Date?
    /// 포인터 없는 화면을 재생하고 있는지. 한 번 바꾸면 창을 닫을 때까지 그대로 두어 되돌릴 때마다 갈아 끼우지 않는다.
    private(set) var clean = false
    @Watched var pictures = PictureStore.all()
    /// 화면과 소리가 멈춘 곳. 창을 열고 나서 천천히 찾는다.
    @Watched private(set) var calm: [Calm] = []
    /// 제안을 가리키고 있으면 시간 줄에 자리를 비춘다.
    @Watched var pointsCalm = false
    @Watched private var calmMap: CalmMap? { didSet { listen() } }
    private var looking: Task<Void, Never>?
    private var studies = 0
    let presets = PresetStore.of(MovieModel.defaults), popup = PopupState(), renderer: Renderer
    /// 배경을 마지막으로 바꾼 때. 이어서 바꾸면 한 번에 취소된다.
    var stageTouch: Date?
    /// 점검할 때는 사용자의 설정을 건드리지 않는다.
    static var defaults: UserDefaults? = .standard
    private var work: Task<Void, Never>?, crammed = false
    /// 옮긴 자리의 장면이 아직 준비되지 않았는지.
    var seeking: Bool { deck.phase == .preparing }
    private var plan: [Clip] = [], laid: Stock

    /// film을 주면 그 완성본을 저장할 때의 편집으로 원본(url)을 연다. 적힌 편집이 없으면 열지 않는다.
    static func load(_ url: URL, film: URL? = nil) async -> MovieModel? {
        guard let main = await Piece.load(url) else { return nil }
        let poster = await poster(main.asset, duration: main.seconds, size: main.size)
        var note = MovieNote.work(film ?? url, film: film != nil, duration: main.seconds), songs: [String: Song] = [:], pieces: [String: Piece] = [:]
        if film != nil, note == nil { return nil }
        if let saved = note?.stock {
            for f in Set(saved.compactMap(\.file)) { pieces[f] = await Piece.load(Joined.url(f), joined: true); Joined.touch(f) }
            // 찾을 수 없는 것은 그 자리만 빼고 나머지 편집은 살린다.
            var stock = Stock(own: main.seconds, saved)
            for i in stock.all.indices.reversed() where stock.all[i].file.map({ pieces[$0] == nil }) ?? false {
                guard stock.all.count > 1 else { note = nil; stock = Stock(own: main.seconds); break }
                let (next, shift) = stock.removing(i); note?.move(shift, from: stock); stock = next; if note?.clips?.isEmpty == true { note?.clips = nil }
            }
            if stock.files.count < Set(saved.compactMap(\.file)).count { HUD.show(L("이어 붙인 영상 가운데 찾을 수 없는 것을 뺐습니다")) }
            note?.stock = stock.isPlain ? nil : stock.all
        }
        for t in note?.tunes ?? [] { songs[t.file] = try? await Song.load(MusicStore.url(t.file)); MusicStore.touch(t.file) }
        if let t = note?.tunes, t.contains(where: { songs[$0.file] == nil }) { note?.tunes = t.filter { songs[$0.file] != nil }; HUD.show(L("넣었던 음악 파일을 찾을 수 없습니다")) }
        for f in Set((note?.says ?? []).flatMap { [$0.file, $0.clean].compactMap { $0 } }) { songs[f] = try? await Song.load(MusicStore.url(f)); MusicStore.touch(f) }
        if let s = note?.says, s.contains(where: { songs[$0.file] == nil && $0.clean.flatMap { songs[$0] } == nil }) { note?.says = s.filter { songs[$0.file] != nil || $0.clean.flatMap { songs[$0] } != nil }; HUD.show(L("입혔던 목소리 파일을 찾을 수 없습니다")) }
        for e in note?.effects ?? [] where songs[e.file] == nil { if let u = try? Effect.url(e.file) { songs[e.file] = try? await Song.load(u) }; if Sfx.of(e.file) == nil { MusicStore.touch(e.file) } }
        if let e = note?.effects, e.contains(where: { songs[$0.file] == nil }) { note?.effects = e.filter { songs[$0.file] != nil }; HUD.show(L("넣었던 효과음 파일을 찾을 수 없습니다")) }
        let m = MovieModel(main, pieces, poster: poster, note: note, songs: songs, film: film)
        if let film, let t = Ties.find(film) {
            if let q = t.card.from?.quality.flatMap(MovieExport.Quality.init(saved:)) { m.quality = q }
            m.pace = t.card.from?.pace
            let touched = FileManager.default.fileExists(atPath: t.next.path)
            m.turn = .resumed(touched: touched)
            if !touched { m.asMade = (m.now, m.quality, m.pace) }
        }
        m.gifRate = m.gifRates.last { $0 <= m.gifRate } ?? m.gifRates[0]
        if main.least.isFinite, main.least > 0 { m.beat = min(0.1, max(1 / 60, main.least)) }
        return m
    }
    private init(_ main: Piece, _ pieces: [String: Piece], poster: CGImage, note: MovieNote.Work?, songs: [String: Song], film: URL?) {
        let stock = Stock(own: main.seconds, note?.stock), basis = Basis(stock, main, pieces)
        self.film = film; self.songs = songs; self.main = main; self.pieces = pieces; self.stock = stock; self.basis = basis; laid = stock
        renderer = Renderer(poster)
        url = main.url; size = main.size
        bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        reel = Reel(duration: stock.duration, clips: note?.clips, edges: stock.edges)
        let heard = Self.fit(note?.sound, basis.channels.count)
        levels = heard; loud = heard.map { $0 == 0 ? 1 : $0 }
        if let w = note { zoomOn = w.on; zooms = w.zooms; stage = w.stage ?? Stage(); crop = w.crop; panWork = w.pan ?? PanWork(); if basis.raw != nil { look = w.pointer } }
        deck = Deck(AVPlayerItem(asset: main.asset))
        face = note?.face ?? faceBase; notes = note?.notes ?? []; signs = note?.signs ?? []; secrets = note?.secrets; captions = note?.captions ?? []; captionLook = note?.captionLook ?? Self.lastCaption
        tunes = note?.tunes ?? []; if let v = tunes.first?.level, v > 0 { loudTune = v }
        effects = note?.effects ?? []; effectLevel = note?.effectLevel ?? 1; if effectLevel > 0 { loudEffect = effectLevel }
        says = note?.says ?? []; sayLevel = note?.sayLevel ?? 1; if sayLevel > 0 { loudSay = sayLevel }; polished = note?.raw != true
        deck.turned = { [weak self] on in guard let self else { return }; if self.playing != on { self.playing = on } }
        deck.moved = { [weak self] _ in self?.follow() }
        deck.geared = { [weak self] in guard let self else { return }; if self.gait != self.deck.pace { self.gait = self.deck.pace }; if self.looping != (self.deck.over != nil) { self.looping = self.deck.over != nil } }
        // 되풀이하는 동안 고른 것의 길이를 바꾸면 다음 바퀴부터 그 길이로 돈다.
        deck.again = { [weak self] old in guard let self else { return old }; self.sought = true; return self.hasPick ? self.pickedStretch : old }
        refresh(); hear()
        if !deck.hasFace { seat() }
        if trim.start > 0 { seek(reel.clips[0].start) }
        study(); glide()
    }
    /// 아직 보지 않은 파일의 작은 그림을 읽고, 멈춘 곳과 말소리를 찾는다. 파일마다 한 번만 한다.
    private func study() {
        calmMap = mergedCalm; speech = mergedTalk; swells = mergedSwells
        let ready = used.allSatisfy(\.looked)
        looked = ready; listened = ready || voice == nil
        guard !ready else { return }
        studies += 1; let turn = studies, before = looking
        looking = Task { [weak self] in
            // 앞서 보던 파일을 마저 본 뒤에 새 파일을 본다.
            await before?.value
            while let self, !self.closed, !Task.isCancelled, self.studies == turn, let p = self.used.first(where: { !$0.looked }) { await self.study(p) }
            if let self, !self.closed, self.studies == turn { self.looked = true; self.listened = true }
        }
    }
    private func study(_ p: Piece) async {
        let voice = voice, map = basis.pieces.firstIndex { $0 === p }.map { basis.maps[$0] } ?? []
        // 말소리를 먼저 알아야 음악을 줄이고 자막을 권할 수 있다.
        let mine = map.firstIndex { $0 == voice }, order = p.sounds.indices.sorted { a, _ in a == mine }
        let talk = order.isEmpty ? nil : Task { [weak self] in
            for k in order where !Task.isCancelled {
                // 물결과 말소리를 한 번에 읽는다.
                let job = Task.detached(priority: .utility) { await Swell.read(p.asset, p.sounds[k]).map { ($0.swell, k == mine ? Speech.spans(CalmMap.loud($0.volumes)) : []) } }
                let found = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                p.swells[k] = found?.0
                if let self, !self.closed { self.swells = self.mergedSwells }
                guard k == mine else { continue }
                p.talk[k] = found?.1 ?? []
                if let self, !self.closed { self.speech = self.mergedTalk; if self.used.count == 1 { self.listened = true }; if self.tune != nil { self.hear() } }
            }
        }
        await withTaskCancellationHandler {
            await loadThumbs(p)
            let moves = (p.raw?.track.spots.map(\.t) ?? []) + p.clicks.map(\.t), screen = p.raw?.screen, url = p.url, seconds = p.seconds
            let scan = Task.detached(priority: .utility) { await CalmMap.scan(url, screen: screen, duration: seconds, moves: moves) }
            p.calm = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            await talk?.value
        } onCancel: { talk?.cancel() }
        guard !closed, !Task.isCancelled else { return }
        p.looked = true; calmMap = mergedCalm; speech = mergedTalk
    }
    @Watched private(set) var looked = false
    /// 필름에 그릴 소리 물결.
    @Watched private(set) var swells = Swells()
    @Watched private(set) var listened = false
    /// 소리를 끄거나 켜면 멈춘 곳도 달라진다.
    private func listen() { let told = says.map { Calm(start: $0.at, end: reel.source(reel.joined($0.at) + $0.length)) }, next = (calmMap?.spans(heard: levels.map { $0 > 0 }) ?? []).filter { c in !told.contains { $0.start < c.end && $0.end > c.start } }; if next != calm { calm = next } }
    /// 조각이나 빠르기가 바뀌었으면 이은 동영상으로 바꿔 끼운다. 보이던 장면은 새 장면이 준비될 때까지 남는다.
    @discardableResult func refresh() -> Bool {
        let raw = raw, bare = clean || raw != nil && (remakes || side == .pointer || side == .face)
        let sound = sample == nil ? backing : rehearsal
        guard bare != clean || stock != laid || !(sound ?? Backing()).fits(placed ?? Backing()) || reel.plan.map({ [$0.start, $0.end, $0.rate] }) != plan.map({ [$0.start, $0.end, $0.rate] }) else { return false }
        let next = reel.plan, lanes = bare ? basis.bare : basis.lanes
        func build() throws -> Cut {
            if next.isEmpty, !bare, sound == nil, stock.isPlain { return Cut(film: main.asset) }
            let made = try Reel.compose(lanes, next.isEmpty ? [Clip(start: 0, end: duration)] : next, size: size)
            if let sound { try Reel.lay(sound, { self.songs[$0]?.track ?? self.pitched($0) }, into: made.film) }
            return Cut(film: made.film, canvas: made.canvas)
        }
        guard let film = try? build() else { HUD.show(L("동영상을 이을 수 없습니다")); return false }
        let cut = next != plan || stock != laid
        plan = next; clean = bare; placed = sound; laid = stock
        if cut || !deck.hasFace { seat() }
        let item = film.item()
        // 저장할 때 쓰는 spectral은 소리를 내기까지 0.06초쯤 더 걸려, 이어 재생할 때마다 앞소리가 빠진다.
        item.audioTimePitchAlgorithm = .timeDomain
        deck.load(item, at: reel.joined(time))
        hear()
        return true
    }
    /// 높낮이를 바꾼 소리. 한 번 연 것은 들고 있는다.
    private func pitched(_ name: String) -> AVAssetTrack? {
        if let t = tuned[name] { return t.1 }
        guard Pitched.split(name) != nil, let u = try? Effect.url(name) else { return nil }
        let a = AVURLAsset(url: u, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let t = a.tracks(withMediaType: .audio).first else { return nil }
        tuned[name] = (a, t); return t
    }
    /// 얼굴 영상도 같은 조각으로 이어 둔다.
    private func seat() {
        guard let f = raw?.face else { return }
        func build() throws -> AVAsset {
            if stock.isPlain { return plan.isEmpty ? f.asset : try Reel.compose([f.video], plan) }
            return try Reel.compose([Lane(.video, ownBits.map { .init(track: f.video, start: $0.start, length: $0.length, at: $0.at) })], plan.isEmpty ? [Clip(start: 0, end: duration)] : plan, size: .zero).film
        }
        guard let film = try? build() else { return }
        deck.load(face: AVPlayerItem(asset: film))
    }
    /// 재생 중에 바꿔도 바로 들린다.
    private func hear() {
        listen()
        guard let item = deck.item else { return }
        // 놓인 자리는 재생하고 있는 동영상의 것을, 크기는 지금 것을 쓴다.
        var b = placed
        if b?.music != nil { guard let m = tune, let score else { return }; b?.music = .init(file: m.file, score: score, level: m.level) }
        b?.level = sample != nil && effectLevel == 0 ? 1 : effectLevel
        let now = Dictionary(effects.map { ($0.id, $0.shape) }, uniquingKeysWith: { a, _ in a })
        let rows = b?.rows ?? []
        b?.rows = rows.map { $0.map { s in var s = s; if let id = s.id, let n = now[id] { s.shape = n }; return s } }
        // 다시 녹음하는 동안에는 바뀔 말이 들리지 않게 한다.
        b?.voiceLevel = take?.phase == .rolling ? 0 : sayLevel
        item.audioMix = Loudness.mix(item.asset.tracks(withMediaType: .audio), levels, music: b)
    }
    private var tuned: [String: (AVURLAsset, AVAssetTrack)] = [:]
    /// 녹음을 시작하거나 끝낼 때 소리를 다시 맞춘다.
    func hearTake() { hear() }
    /// 녹음하는 동안의 재생 위치.
    func show(_ t: Double) { if take != nil, time != t { sought = true; time = t } }
    /// 재생기가 간 만큼 재생선을 옮긴다. 녹음하는 동안에는 녹음이 때를 정한다.
    private func follow() { if take == nil, !closed { time = reel.source(deck.now) } }
    private func loadThumbs(_ p: Piece) async {
        let g = AVAssetImageGenerator(asset: p.asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 240, height: 120)
        // 기본값은 멀리 있는 첫 장면을 가져오기도 해서, 띠가 모두 같은 그림이 된다.
        let near = CMTime(seconds: p.seconds / 60, preferredTimescale: 600)
        g.requestedTimeToleranceBefore = near; g.requestedTimeToleranceAfter = near
        var all = [CGImage]()
        for i in 0..<12 {
            guard !closed, !Task.isCancelled else { return }
            let t = CMTime(seconds: p.seconds * (Double(i) + 0.5) / 12, preferredTimescale: 600)
            if let image = try? await g.image(at: t).image { all.append(image); strips[p.url] = all }
        }
    }
    func close() {
        recital?.cancel(); scribeWork?.cancel(); glideWork?.cancel(); huntWork?.cancel(); listening?.cancel(); finishWriting(); endEdit()
        sharpening?.cancel(); tow.run(0) { _ in false }
        looking?.cancel(); adding?.cancel(); joinWork?.cancel()
        work?.cancel()
        closed = true; MovieNote.flush()
        deck.close()
    }
    private(set) var closed = false

    // MARK: 재생

    func togglePlay() {
        if take != nil { recital?.finish(); return }
        finishWriting()
        if playing { stopPlaying(); return }
        rewind(); deck.play(from: trim.start, until: trim.end)
    }
    /// 원본의 때로 옮긴다.
    func seek(_ t: Double) { endSample(back: false); move(t); findBeat() }
    private func move(_ t: Double) {
        let u = reel.joined(min(duration, max(0, t)))
        sought = true
        time = reel.isCut(t) ? reel.source(u) : min(duration, max(0, t))
        deck.cue(u)
    }
    /// 끄는 중(beginEdit 뒤)에는 첫 조각 안에서만 당기고, 단추로 정하면 그 앞의 조각을 모두 버린다.
    func setStart(_ t: Double) {
        guard take == nil else { return }
        stopPlaying()
        if before != nil { reel.setStart(t) } else { edit { reel.dropBefore(t) } }
        seek(reel.clips[0].start)
    }
    func setEnd(_ t: Double) {
        guard take == nil else { return }
        stopPlaying()
        if before != nil { reel.setEnd(t) } else { edit { reel.dropAfter(t) } }
        seek(reel.clips.last!.end)
    }
    func stopPlaying() { deck.stop() }

    /// 이어 붙인 영상에 소리가 더 있으면 녹음한 크기로 더한다.
    private static func fit(_ v: [Double]?, _ n: Int) -> [Double] { Loudness.checked(v.map { Array(($0 + Array(repeating: 1, count: max(0, n - $0.count))).prefix(n)) }, count: n) }
    /// 적어 둔 편집을 그대로 입는다. 실행 취소와 이어 붙이기가 함께 쓴다. 원본의 짜임새가 먼저여야 나머지의 때가 맞는다.
    func wear(_ w: MovieNote.Work) {
        let next = Stock(own: main.seconds, w.stock)
        if next != stock { stock = next }
        face = w.face ?? faceBase; notes = w.notes ?? []; signs = w.signs ?? []; secrets = w.secrets; if captions != w.captions ?? [] { captions = w.captions ?? [] }; if let l = w.captionLook { captionLook = l }; look = w.pointer
        let heard = Self.fit(w.sound, basis.channels.count); if loud.count != heard.count { loud = heard.map { $0 == 0 ? 1 : $0 } }; levels = heard
        tunes = w.tunes ?? []; effects = w.effects ?? []; effectLevel = w.effectLevel ?? 1; says = w.says ?? []; sayLevel = w.sayLevel ?? 1; polished = w.raw != true
        stage = w.stage ?? Stage(); crop = w.crop; panWork = w.pan ?? PanWork(); zoomOn = w.on; if zooms != w.zooms { zooms = w.zooms }
        reel = Reel(duration: duration, clips: w.clips, edges: stock.edges)
    }

    // MARK: 내보내기

    var changed: Bool { changed(quality, rate(quality)) }
    func changed(_ q: MovieExport.Quality, _ rate: Int) -> Bool { !reel.isWhole || !stock.isPlain || q != .original || rate < sourceRate || levels.contains { $0 != 1 } || tune != nil || !effects.isEmpty || !says.isEmpty || !activeZooms.isEmpty || dressed.backdrop != nil || crop != nil || !notes.isEmpty || !signs.isEmpty || secrets.map { $0.count > 0 } == true || !burned.isEmpty || remakes }

    private func start(_ job: @escaping @MainActor () async throws -> Void) {
        guard progress == nil else { return }
        finishWriting(); endSample(); stopPlaying()
        progress = 0
        work = Task {
            do { try await job() }
            catch is CancellationError { HUD.show(L("내보내기를 취소했습니다")) }
            catch { if !Task.isCancelled || crammed { Library.failed(error, L("내보내기 실패: \(error.localizedDescription)")) } }
            progress = nil; crammed = false
        }
    }
    func cancel() { work?.cancel() }

    /// 다 만들 때까지 기다린다. 그만두거나 실패하면 없다.
    private func deliver(_ job: @escaping @MainActor () async throws -> URL) async -> URL? {
        guard progress == nil else { return nil }
        var out: URL?
        start { out = try await job() }
        await work?.value
        return out
    }
    private func pack(_ to: URL) async throws {
        keep()
        let movie = url, film = film, busy = Busy(L("이어서 편집할 파일 만들기")); defer { busy.end() }
        let job = Task.detached(priority: .userInitiated) { [weak self] in
            var last = 0.0
            try FilmPack.write(movie, film: film, to: to) { p in
                guard p - last > 0.01 else { return }
                last = p; Task { @MainActor in if self?.progress != nil { self?.progress = p } }
            }
        }
        try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    private var title: String { (film ?? url).deletingPathExtension().lastPathComponent }
    /// 완성한 동영상이나 이어서 편집할 파일을 보낸다. 만드는 동안에는 창 위에 막대가 보인다.
    private(set) lazy var sharer: Sharer = {
        let s = Sharer(long: { [weak self] in await self?.deliver { [weak self] in guard let self else { throw CancellationError() }; return try await self.export() } })
        s.shot = { [weak self] in self.flatMap { m in m.crop == nil ? m.renderer.base : m.cropped(m.renderer.base) } }
        s.editable = { [weak self] in
            guard let self else { return nil }
            let to = Sharer.place(self.title, Project.ext)
            return await self.deliver { [weak self] in try await self?.pack(to); return to }
        }
        return s
    }()
    /// 이어서 편집할 파일로 저장한다.
    func saveWork() {
        guard progress == nil, take == nil else { return }
        finishWriting()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Project.type]; panel.nameFieldStringValue = title + "." + Project.ext
        panel.message = L("잘라 낸 장면과 소리의 원본도 들어갑니다. 다른 사람에게는 완성본을 보내세요.")
        guard AppWindows.ask(panel) == .OK, let to = panel.url else { return }
        start { [self] in try await pack(to); HUD.show(L("이어서 편집할 파일을 저장했습니다")) }
    }

    /// 고친 대로 만드는 법. 저장할 때와 크기를 어림할 때가 같은 것을 쓴다.
    /// span은 이은 때의 그 사이만 만들 때 쓴다.
    func recipe(_ q: MovieExport.Quality, rate r: Int? = nil, spots: [Trim] = [], span: Trim? = nil, silent: Bool = false) -> @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> Void {
        // 돌려서 보여 주는 동영상은 바로 세워 놓고 글을 얹는다. 자를 때도 배경 없는 판에 남긴 곳만 놓는다.
        let turned = crop != nil || !(notes.isEmpty && signs.isEmpty && secretItems.on.isEmpty && burned.isEmpty) && !main.video.preferredTransform.isIdentity ? Plate.clear(frame(q)) : nil, plate = plate(q) ?? turned
        let pace = Pace.plan(q, rate: r ?? rate(q), source: sourceRate)
        let source = url, trim = span ?? trim, muted = silent || muted, levels = levels, zooms = joinedZooms, pan = pan, plan = reel.plan, pointer = pointerFilm, face = faceFilm, music = backing, footage = stock.isPlain ? nil : basis.footage, holes = holes
        let notes = noteFilm(card: plate?.card.size ?? frame(q), space: ZoomPainter.film), signs = signFilm(card: plate?.card.size ?? frame(q), space: ZoomPainter.film)
        return { to, tell in
            try await MovieExport.run(source, to: to, trim: trim, spots: spots, quality: q, pace: pace, muted: muted, levels: levels, zooms: zooms, pan: pan, plan: plan, plate: plate, pointer: pointer, face: face, notes: notes, signs: signs, music: music, footage: footage, holes: holes, progress: tell)
        }
    }
    func gifRecipe(_ fps: Int? = nil, only: [Int]? = nil) -> @Sendable (URL) async throws -> Void {
        let source = url, range = trim, zooms = joinedZooms, pan = pan, plan = reel.plan, pointer = pointerFilm, face = faceFilm, footage = stock.isPlain ? nil : basis.footage, holes = holes, whole = frameSize, k = min(1, 960 / whole.width), small = CGSize(width: (whole.width * k).rounded(), height: (whole.height * k).rounded())
        let plate = gifPlate() ?? (crop == nil ? nil : Plate.clear(small))
        let notes = noteFilm(card: plate?.card.size ?? small, space: CGColorSpace(name: CGColorSpace.sRGB)!), signs = signFilm(card: plate?.card.size ?? small, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        let fps = Double(fps ?? gifRate)
        return { to in try await GIF.convert(source, to: to, fps: fps, only: only, trim: range, zooms: zooms, pan: pan, plan: plan, plate: plate, pointer: pointer, face: face, notes: notes, signs: signs, footage: footage, holes: holes) }
    }
    /// 이은 때 u의 완성된 모습 한 장. 저장할 때와 같은 길로 만들어 완성본과 똑같다.
    func still(_ u: Double) async throws -> CGImage {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        var span = Trim(duration: reel.total); span.setEnd(min(reel.total, u + 0.2)); span.setStart(u)
        try await glided()
        try await recipe(.original, span: span, silent: true)(temp) { _ in }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: temp)); g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        return try await g.image(at: CMTime(seconds: max(0, u - span.start - 0.02), preferredTimescale: 600)).image
    }
    /// 에이전트가 시킨 저장. 화면에는 직접 저장할 때와 똑같이 보인다.
    func deliver() async throws -> URL {
        var made: Result<URL, Error>?
        guard progress == nil else { throw CaptureError(L("이미 저장하는 중입니다.")) }
        finishWriting(); endSample(); stopPlaying(); progress = 0
        let job = Task { do { made = .success(try await export()) } catch { made = .failure(error) }; progress = nil; crammed = false }
        work = job; await job.value
        return try made!.get()
    }
    /// 고친 대로 새 동영상을 만든다.
    func render(to temp: URL, tell: (@Sendable (Double) -> Void)? = nil) async throws {
        // 긴 영상은 수십 GB가 되기도 한다. 디스크가 가득 차 다른 앱까지 멈추기 전에 그만둔다.
        let room = Task { [weak self] in
            while !Task.isCancelled {
                if let n = DiskRoom.free(at: temp), DiskRoom.level(n) == .full { self?.crammed = true; self?.work?.cancel(); return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        crammed = false
        let busy = Busy(L("동영상 저장"))
        defer { room.cancel(); busy.end() }
        do {
            try await glided()
            try await recipe(quality)(temp) { [weak self] p in
                tell?(p)
                Task { @MainActor in if self?.progress != nil { self?.progress = p } }
            }
        } catch { if crammed { throw CaptureError(L("저장 공간이 모자랍니다. 공간을 비우거나 화질을 '작게'로 바꿔 주세요.")) }; throw error }
    }
    /// 바뀐 것이 없으면 원본을, 있으면 새로 만든 파일을 돌려준다. 다 만든 뒤에만 보관함에 넣는다.
    /// 완성본을 열고 아무것도 고치지 않았으면 그 완성본이다.
    func export() async throws -> URL {
        try await hunted()
        guard changed else { return url }
        let work = now, quality = quality, pace = pace
        if let film, let a = asMade, a == (work, quality, pace), FileManager.default.fileExists(atPath: film.path) { return film }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        try await render(to: temp)
        let out = Library.newURL("mov")
        try FileManager.default.moveItem(at: temp, to: out)
        let source = url, film = film
        // 새 완성본에 편집을 적은 뒤에만 앞의 것을 치운다. 적지 못했으면 고치던 것이 여기에만 있다.
        await Task.detached(priority: .userInitiated) { if MovieNote.finish(out, from: source, work, quality: quality, pace: pace), let film { MovieNote.rest(film) } }.value
        return out
    }
    private func sizes(_ out: URL) -> String {
        func text(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
        if out == film { return text((try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return out == url ? text(bytes) : "\(text(bytes)) → \(text((try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))"
    }
    func save() {
        start { [self] in
            let out = try await export()
            _ = try Library.keep(out)
            HUD.show(L("\(Library.shelfName)에 저장했습니다 (\(sizes(out)))"))
        }
    }
    func copy() {
        start { [self] in
            let out = try await export()
            Library.copyToPasteboard(out)
            HUD.show(L("복사했습니다 (\(sizes(out)))"))
        }
    }
    func gif() {
        start { [self] in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(UUID().uuidString).gif")
            defer { try? FileManager.default.removeItem(at: temp) }
            try await glided()
            let make = gifRecipe(), task = Task.detached { try await make(temp) }
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            let out = Library.newURL("gif")
            try FileManager.default.moveItem(at: temp, to: out)
            QuickAccess.shared.show(out)
        }
    }
}

struct MovieEditorView: View {
    @Bindable var model: MovieModel
    @ObservedObject var bar = TitleBar()
    var room: PanelRoom?, tip: MovieModel.Side?
    @LocalState private var strip: CGFloat = 0
    @LocalState private var sharing = false
    @LocalState private var choosing: Choosing?
    @Still private var still

    var body: some View {
        VStack(spacing: 0) {
            toolbar.disabled(model.take != nil).opacity(model.take == nil ? 1 : 0.45)
            Divider()
            HStack(spacing: 0) {
            // 패널은 바닥까지 내려온다. 시간 줄 위에만 두면 작은 화면에서 아래쪽이 가려진다.
            HStack(spacing: 0) {
            VStack(spacing: 0) {
            MovieStage(model: model).background(desk ? Color(nsColor: .underPageBackgroundColor) : .black)
                .animation(.easeOut(duration: 0.25), value: desk)
                .overlay { StageHints(model: model).padding(.top, model.noticed ? FilmNotice.room : 0) }
                .overlay { FilmNotice(model: model) }
            .overlay { TakeStage(model: model) }
            Divider().opacity(desk ? 1 : 0)
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 8) {
                        PlayButton(model: model)
                        if model.lanes.count > 2 { FoldButton(model: model).disabled(model.progress != nil || model.take != nil).padding(.top, TimeRule.room).transition(.opacity) }
                    }.zIndex(1)
                    VStack(spacing: 8) {
                        MovieTimeline(model: model).frame(height: TimeRule.film)
                            .background(alignment: .top) { TimeInfo(model: model, grip: MovieTimeline.grip) }
                            .background { GeometryReader { g in Color.clear.onAppear { model.strip = g.frame(in: .named("movie")) }.onChange(of: g.frame(in: .named("movie"))) { _, r in model.strip = r } } }
                        TimeRule(model: model, grip: MovieTimeline.grip).padding(.vertical, -TimeRule.tuck)
                        if !model.lanes.isEmpty { LaneShelf(model: model, grip: MovieTimeline.grip).background { LaneGrid(model: model).padding(.top, -TimeRule.tuck) }.transition(.opacity.combined(with: .offset(y: still ? 0 : -8))) }
                    }
                    .overlay { TimeGuides(model: model) }.background { Aim(model: model) }
                    .allowsHitTesting(model.take == nil)
                    .modifier(StripEdges(model: model, width: strip))
                    .overlay(alignment: .topLeading) { PeekCard(model: model, width: strip) }
                    .background { StripGestures(model: model).padding(.top, -Perch.room).padding(.bottom, -StripFoot.height) }
                    .padding(.bottom, StripFoot.height).overlay(alignment: .bottom) { StripFoot(model: model) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { strip = $0; model.sharpen($0) }
                    .background { Own { Color.clear.onChange(of: model.time) { old, new in model.chase(old, new, strip) } } }
                    VStack(spacing: 8) {
                        JoinButton(model: model)
                        StretchButton(model: model).padding(.top, model.lanes.isEmpty ? 0 : TimeRule.room)
                    }.disabled(model.progress != nil || model.take != nil)
                }
            }.padding(.horizontal, 14).padding(.top, 14 + Perch.room - 8).background { MovieKeys(model: model); Desks.Place(desk: model.desk).frame(width: 0, height: 0) }
            .animation(still ? nil : .snappy(duration: 0.24), value: model.lanes).animation(still ? nil : .snappy(duration: 0.24), value: [model.openLane.map { "\($0)" } ?? "", model.roomy ? "+" : "-"])
            }
                if let side = model.side {
                    // 다른 패널로 바꿀 때는 자리는 그대로 두고 내용만 겹치며 바뀐다.
                    ZStack(alignment: .top) {
                        switch side {
                        case .crop:
                            CropPanel(model: model, close: { model.toggle(.crop) }, needs: { if model.side == .crop { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .backdrop:
                            BackdropPanel(editor: model, presets: model.presets, close: { model.toggle(.backdrop) }, needs: { if model.side == .backdrop { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .pointer:
                            PointerPanel(model: model, close: { model.toggle(.pointer) }, needs: { if model.side == .pointer { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .zoom:
                            ZoomPanel(model: model, close: { model.toggle(.zoom) }, needs: { if model.side == .zoom { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .note:
                            NotePanel(model: model, close: { model.toggle(.note) }, needs: { if model.side == .note { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .sign:
                            // 찾은 것을 보다가 표시를 고르면 그 표시를 고치고, 놓으면 다시 돌아온다.
                            if model.secretOpen, model.pickedMark == nil { SecretPanel(model: model, needs: { if model.side == .sign { room?.fit(content: $0 + 47) } }).transition(.opacity) }
                            else { SignPanel(model: model, close: { model.toggle(.sign) }, needs: { if model.side == .sign { room?.fit(content: $0 + 47) } }).transition(.opacity) }
                        case .clip:
                            ClipPanel(model: model, close: { model.toggle(.clip) }, needs: { if model.side == .clip { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .sound:
                            SoundSide(model: model, close: { model.toggle(.sound) }, needs: { if model.side == .sound { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .face:
                            FacePanel(model: model, close: { model.toggle(.face) }, needs: { if model.side == .face { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        }
                    }.disabled(model.progress != nil).transition(still ? .opacity : .move(edge: .trailing))
                }
            }
            .clipped()
            .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.3), value: model.side)
            .onChange(of: model.side != nil) { _, on in
                // 좁은 창에서 아래쪽 단추가 겹치지 않게 패널 폭만큼은 늘 남긴다.
                room?.window?.contentMinSize.width = MovieEditor.narrowest + (on ? PanelSize.width : 0)
                if !on { room?.restore() }
            }
            SideRail(model: model, preview: tip).disabled(model.take != nil).opacity(model.take == nil ? 1 : 0.45).zIndex(1)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay { if model.pulling { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.music, lineWidth: 3).padding(1.5).allowsHitTesting(false).transition(.opacity) } }
        .animation(.easeOut(duration: 0.14), value: model.pulling)
        .coordinateSpace(.named("movie"))
        .onDrop(of: [.fileURL], delegate: MusicDrop(model: model))
    }
    /// 배경을 다룰 때는 이미지 편집기처럼 회색 작업대에 올린다. 검은 자리는 어두운 배경과 섞여 어디까지 저장되는지 알기 어렵다.
    private var desk: Bool { model.showsBackdrop || model.cropping || model.dressed.backdrop != nil }
    /// 이미지 편집 창과 같은 자리에 내보내기만 둔다. 고치는 일은 오른쪽 줄과 아래에 있다.
    private var toolbar: some View {
        HStack(spacing: 4) {
            // 이미지 편집 창과 같은 자리. 단축키는 MovieKeys가 받는다.
            Own {
                HStack(spacing: 2) {
                    icon("arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo).help("실행 취소 (⌘Z)").accessibilityLabel("실행 취소")
                    icon("arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo).help("다시 실행 (⇧⌘Z)").accessibilityLabel("다시 실행")
                }.disabled(model.progress != nil)
            }
            Spacer(minLength: 0)
            // 앞뒤를 자르는 동안 숫자가 따라 바뀌어도 편집 창 전체를 다시 그리지 않는다.
            Own {
                Button { choosing = .film } label: {
                    HStack(spacing: 6) { Text("\(model.quality.name) · \(model.rate(model.quality))장").font(.system(size: 12, weight: .medium)).monospacedDigit(); chevron(choosing == .film).foregroundStyle(.secondary) }
                        .fixedSize().padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(BarButtonStyle(fill: choosing == .film ? 0.1 : 0.05, tint: .primary))
                .help(L("화질과 초당 장수") + (model.size(.movie(model.quality, model.rate(model.quality))).map { " (\($0))" } ?? "")).accessibilityLabel("화질과 초당 장수")
                .popover(isPresented: open(.film), arrowEdge: .bottom) { SaveChoices(model: model, gif: false) }
            }.padding(.trailing, 4).background { SizeWatch(model: model) }
            if let p = model.progress {
                ProgressView(value: p > 0 ? p : nil).frame(width: 110).padding(.horizontal, 6)
                Button("취소") { model.cancel() }.keyboardShortcut(.cancelAction)
            } else {
                Own {
                    HStack(spacing: 0) {
                    Button { model.gif() } label: { Text("GIF").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.8)).frame(width: 34, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(model.size(.gif(model.gifRate)).map { "남길 구간을 GIF로 만들기 (\($0))" } ?? "남길 구간을 GIF로 만들기")
                    Button { choosing = .gif } label: { chevron(choosing == .gif).foregroundStyle(.secondary).frame(width: 18, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: choosing == .gif ? 0.1 : 0, tint: .primary)).help("GIF 초당 장수").accessibilityLabel("GIF 초당 장수")
                        .popover(isPresented: open(.gif), arrowEdge: .bottom) { SaveChoices(model: model, gif: true) { choosing = nil; model.gif() } }
                    }
                }
                icon("square.and.arrow.up", on: sharing) { sharing = true }.help("공유").accessibilityLabel("공유")
                    .background { AnchorView(view: model.sharer.anchor) }
                    .popover(isPresented: $sharing, arrowEdge: .bottom) { FilmSharePanel(model: model, sharer: model.sharer) { sharing = false } }
                icon("doc.on.doc") { model.copy() }.help("복사 (⌘C)").accessibilityLabel("복사")
                Button { model.save() } label: { Text("저장").font(.system(size: 12.5, weight: .semibold)).fixedSize().padding(.horizontal, 14).frame(height: 28).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0)).help("저장 (⌘S)")
                    .foregroundStyle(.white).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 6)
            }
        }
        .padding(.leading, bar.leading).padding(.trailing, 12).frame(height: TitleBar.height)
        .background(WindowDragArea())
    }
    private enum Choosing { case film, gif }
    private func open(_ c: Choosing) -> Binding<Bool> { Binding(get: { choosing == c }, set: { if !$0, choosing == c { choosing = nil } }) }
    private func chevron(_ on: Bool) -> some View {
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).rotationEffect(.degrees(on ? 180 : 0)).animation(still ? nil : .snappy(duration: 0.22), value: on)
    }
    private func icon(_ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.accentColor : .primary.opacity(0.8)).frame(width: 32, height: 28).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: on ? 0.09 : 0, tint: .primary))
    }
    static func label(_ q: MovieExport.Quality, _ model: MovieModel, size: Bool = false) -> String {
        let s = model.frame(q), n = size ? model.size(.movie(q, model.rate(q))) : nil
        return L("\(q.name) (\(Int(s.width))×\(Int(s.height)), \(model.rate(q))장)") + (n.map { " · \($0)" } ?? "")
    }
}

/// 편집을 잠깐 멈추면 저장할 크기를 다시 잰다. 고칠 때마다 달라지는 값을 여기서만 읽는다.
private struct SizeWatch: View {
    let model: MovieModel
    var body: some View {
        Color.clear.task(id: model.sizeKey) {
            // 점검하는 동안에는 저절로 재지 않는다. 다른 점검의 시간이 흔들리지 않게 한다.
            guard !Moment.held, (try? await Moment.wait(1.2)) != nil else { return }
            await model.measure()
        }
    }
}

/// 영상 위에 잠깐 뜨는 안내. 때에 따라 나타나므로 편집 창 전체와 따로 둔다.
private struct StageHints: View {
    let model: MovieModel
    var body: some View {
        Color.clear.allowsHitTesting(false)
        .overlay(alignment: .bottom) {
            if model.canAim, !model.aimed {
                Label("끌어서 보여 줄 곳 맞추기", systemImage: "hand.draw").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.bottom, 14)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.canAim && !model.aimed)
        .overlay(alignment: .top) {
            if slides {
                Label("끌어서 보여 줄 곳 바꾸기", systemImage: "arrow.left.and.right").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.top, 14)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: slides)
        .overlay(alignment: .bottom) {
            if model.canSize, !model.sized, !(model.canAim && !model.aimed) {
                Label("포인터를 끌면 크기가 바뀝니다", systemImage: "cursorarrow").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.bottom, 14)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.canSize && !model.sized)
        .overlay(alignment: .top) {
            if model.canSeat, !model.seated {
                Label("얼굴을 끌면 다른 구석으로 옮겨집니다", systemImage: "hand.draw").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.top, 14)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.canSeat && !model.seated)
        .overlay(alignment: .top) {
            if hintsNote {
                Label("글을 누르면 고치고, 끌면 옮깁니다", systemImage: "textformat").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.top, 14)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hintsNote)
    }
    private var hintsNote: Bool { model.side == .note && !model.noted && !model.playing && model.writing == nil && model.pickedWords.map { model.time >= $0.start && model.time < $0.end } == true }
    private var slides: Bool { model.canPan && !model.slid && model.side == .backdrop && !(model.canSeat && !model.seated) }
}
