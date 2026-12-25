import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 동영상의 앞뒤를 자르고 용량을 줄이는 창.
@MainActor
final class MovieEditor: NSObject, NSWindowDelegate {
    private(set) static var open: [URL: MovieEditor] = [:]
    static let narrowest: CGFloat = 720
    static let types: [UTType] = [.quickTimeMovie, .mpeg4Movie]
    static func canOpen(_ url: URL) -> Bool { ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) }

    private let window: NSWindow
    let model: MovieModel
    private let bar = TitleBar(), room = PanelRoom()

    /// 열렸을 때만 opened를 부른다.
    static func open(_ url: URL, opened: @escaping () -> Void = {}) {
        if let e = open[url] { AppWindows.present(e.window); opened(); return }
        Task {
            guard let model = await MovieModel.load(url) else { HUD.show("동영상을 열 수 없습니다"); return }
            // 읽는 동안 같은 파일을 한 번 더 열었을 수 있다.
            if let e = open[url] { AppWindows.present(e.window) } else { open[url] = MovieEditor(model) }
            opened()
        }
    }

    private init(_ model: MovieModel) {
        self.model = model
        let first = Self.opening(model.size, in: NSScreen.main!.visibleFrame.size, kept: Self.kept)
        window = NSWindow(contentRect: CGRect(origin: .zero, size: first),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = model.url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: Self.narrowest, height: 380)
        bar.attach(window, content: MovieEditorView(model: model, bar: bar, room: room))
        room.window = window; room.wider = PanelSize.width
        window.center()
        AppWindows.present(window)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window, weak model] e in
            guard let window, e.window === window else { return e }
            // 글을 쓰는 동안에는 글상자가 모두 받는다.
            if let pen = window.firstResponder as? NotePen { return pen.take(e) ? nil : e }
            if let pen = window.firstResponder as? LinePen { return pen.take(e) ? nil : e }
            if let model, MainActor.assumeIsolated({ model.take != nil }) { return MainActor.assumeIsolated { model.takeKey(Self.latin(e)) } ? nil : e }
            return MainActor.assumeIsolated { (model?.arrow(e) == true || model?.noteKey(e) == true || model?.eraseKey(e) == true) } ? nil : Self.latin(e)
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
    static var kept: CGSize? {
        get { (MovieModel.defaults?.array(forKey: keptKey) as? [Double]).flatMap { $0.count == 2 && $0.allSatisfy { $0 > 0 } ? CGSize(width: $0[0], height: $0[1]) : nil } }
        set { MovieModel.defaults?.set(newValue.map { [Double($0.width), Double($0.height)] }, forKey: keptKey) }
    }
    /// 끌어서 바꾼 크기만 기억한다. 패널이 넓힌 만큼은 뺀다.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard !window.styleMask.contains(.fullScreen), let s = window.contentView?.frame.size else { return }
        Self.kept = CGSize(width: s.width - (model.side == nil ? 0 : PanelSize.width), height: s.height)
    }
    private var keys: Any?
    /// 한글 입력 상태에서도 단축키가 듣도록, 글자 대신 누른 자리로 바꿔 준다.
    nonisolated static func latin(_ e: NSEvent) -> NSEvent {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty, let c = [UInt16(11): "b", 1: "s", 4: "h", 9: "v", 35: "p", 46: "m", 3: "f", 6: "z", 8: "c", 0: "a", 17: "t"][e.keyCode], e.characters?.first?.isASCII == false else { return e }
        return NSEvent.keyEvent(with: .keyDown, location: e.locationInWindow, modifierFlags: e.modifierFlags, timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: e.isARepeat, keyCode: e.keyCode) ?? e
    }
    func windowWillClose(_ notification: Notification) {
        bar.detach()
        if let keys { NSEvent.removeMonitor(keys) }; keys = nil
        model.close()
        Self.open[model.url] = nil
        AppWindows.closed(window)
    }
}

@MainActor
final class MovieModel: ObservableObject {
    let url: URL, size: CGSize, bytes: Int, hasSound: Bool
    let duration: Double
    /// 조각을 자르거나 빠르기를 바꾸면 이은 동영상으로 새로 만든다. 재생 위치는 이은 때로 잰다.
    private(set) var player: AVPlayer
    @Published var reel: Reel
    /// 남길 구간(이은 때).
    var trim: Trim { reel.window }
    /// 재생 위치(원본의 때).
    @Published private(set) var time = 0.0
    @Published private(set) var playing = false
    @Published private(set) var thumbs: [CGImage] = []
    @Published var quality = MovieExport.Quality.original
    /// 소리마다의 크기. 1이 녹음한 그대로다.
    @Published var levels: [Double] { didSet { if levels != oldValue { for i in levels.indices where levels[i] > 0 { loud[i] = levels[i] }; hear() } } }
    /// 끄기 전의 크기.
    private(set) var loud: [Double]
    let sounds: [String]
    /// 내보내는 중이면 0~1.
    @Published private(set) var progress: Double?
    /// 녹화하면서 누른 곳. 다른 앱의 동영상에는 없다.
    let clicks: [ClickSpot]
    @Published var zoomOn = false
    @Published var zooms: [Zoom] = []
    /// 고른 줌. 줌과 조각은 한 번에 하나만 고른다.
    @Published var picked: UUID? { didSet { if picked != nil { alone(.zoom) } } }
    @Published var pickedClip: UUID? { didSet { if pickedClip != nil { alone(.clip) } } }
    @Published var pickedTune: UUID? { didSet { if pickedTune != nil { alone(.tune) } } }
    @Published var pickedEffect: UUID? { didSet { if pickedEffect != nil { alone(.effect) } } }
    @Published var pickedSpan: UUID? { didSet { if pickedSpan != nil { alone(.span) } } }
    @Published var pickedNote: UUID? { didSet { if pickedNote != nil { alone(.note); if captionTab { captionTab = false } }; if let w = writing, w != pickedNote { finishWriting() } } }
    /// 영상 위에 얹은 설명 글.
    @Published var notes: [Note] = []
    /// 말소리에서 받아 적은 자막과 그 모양.
    @Published var captions: [Caption] = []
    @Published var captionLook = CaptionLook()
    @Published var pickedCaption: Caption.Key? { didSet { if pickedCaption != nil { alone(.caption); captionTab = true } } }
    /// 고쳐 쓰고 있는 줄과 커서를 놓을 자리.
    @Published var typedCaption: Caption.Key?
    var captionCaret: Int?
    /// 맞는지 묻고 있는 낱말.
    @Published var askedWord: Ask?
    /// 받아 적는 동안의 모습.
    @Published var scribing: Writing?
    var scribeWork: Task<Void, Never>?, listening: Task<Void, Never>?, heardFiles: Set<String> = [], captionMemo = CaptionMemo()
    @Published var askedTrack: Int?
    /// 글 패널에서 자막을 보고 있는지.
    @Published var captionTab = false { didSet { if captionTab != oldValue, side == .note { unfold(captionTab ? .caption : .note) } } }
    /// 지금 쓰고 있는 글과 그 글상자.
    @Published var writing: UUID?
    weak var pen: NotePen?
    /// 글을 끌거나 고쳐 보았으면 안내를 거둔다.
    @Published var noted = false
    /// 내 모습의 자리와 모양, 크게 보이거나 숨는 구간.
    @Published var face = FaceWork()
    var faceTouch: Date?
    /// 얼굴을 끌어 보았으면 안내를 거둔다.
    @Published var seated = false
    /// 얼굴 영상은 따로 재생하며 화면에 맞춘다.
    private(set) var facePlayer: AVPlayer?
    /// 얹은 음악. 나중에 여러 소리를 담을 수 있게 목록으로 둔다.
    @Published var tunes: [Tune] = [] { didSet { if tunes != oldValue { if let v = tune?.level, v > 0 { loudTune = v }; hear() } } }
    private(set) var loudTune = 0.6
    /// 놓은 효과음과 그 크기. 크기는 모두 함께 바뀐다.
    @Published var effects: [Effect] = []
    @Published var effectLevel = 1.0 { didSet { if effectLevel != oldValue { if effectLevel > 0 { loudEffect = effectLevel }; hear() } } }
    private(set) var loudEffect = 1.0
    /// 입힌 목소리와 그 크기, 다듬은 소리를 쓰는지.
    @Published var says: [Say] = [] { didSet { if says != oldValue { hear() } } }
    @Published var sayLevel = 1.0 { didSet { if sayLevel != oldValue { if sayLevel > 0 { loudSay = sayLevel }; hear() } } }
    private(set) var loudSay = 1.0
    @Published var polished = true
    @Published var pickedSay: UUID? { didSet { if pickedSay != nil { alone(.say) } } }
    /// 목소리를 녹음하는 동안의 모습.
    @Published var take: Take? { didSet { if take == nil, oldValue != nil { unfold(.say) } } }
    var recital: Recital?
    /// 읽어 둔 곡. 뺀 음악을 되돌릴 때도 쓴다.
    var songs: [String: Song]
    /// 끌어 왔거나 읽고 있는 음악의 이름. 들어갈 자리를 미리 보여 준다.
    @Published var incoming: String?
    /// 끌어 온 효과음이 들어갈 자리(이은 때)와 길이. 없으면 음악이다.
    @Published var landing: Landing?
    struct Landing: Equatable { var at: Double, length: Double }
    /// 한 장면의 길이. 화살표로 옮길 때 쓴다.
    private(set) var beat = 1.0 / 60
    /// 고른 것을 화살표로 마지막에 옮긴 때와 그것. 이어서 누르면 한 번에 취소된다.
    var nudged: (at: Date, id: UUID)?
    /// 시간 줄을 늘려 보는 정도와 자리.
    @Published var reach = Reach()
    let tow = Tow()
    /// 때를 직접 옮겼는지. 재생기가 뒤늦게 알려 온 때와 가린다.
    var sought = false
    /// 늘렸을 때 더 촘촘히 읽은 그림. 바깥 열쇠는 전체를 나눈 칸의 수다.
    @Published var closeups: [Int: [Int: CGImage]] = [:]
    var sharpening: Task<Void, Never>?
    var film: AVAsset { asset }
    /// 창 안에서 시간 줄의 자리.
    var strip = CGRect.zero
    /// 음악 파일을 창 위로 끌고 있는지.
    @Published var pulling = false
    var adding: Task<Void, Never>?
    /// 말소리만 녹음한 소리의 번호와, 말하는 동안(원본의 때).
    let voice: Int?
    @Published private(set) var speech: [Calm] = []
    /// 재생하고 있는 동영상에 깔린 소리.
    private var placed: Backing?
    /// 한 번 맞춰 보았으면 끌어 보라는 안내를 거둔다.
    @Published var aimed = false
    /// 줌 칸을 끌기 시작할 때의 재생 위치.
    var anchor: Double?
    @Published var done: [MovieNote.Work] = []
    @Published var undone: [MovieNote.Work] = []
    var before: MovieNote.Work?
    /// 영상 뒤의 배경과 놓는 방식.
    @Published var stage = Stage()
    /// 채울 때 보여 줄 곳.
    @Published var panWork = PanWork()
    var panned: (key: PanKey, pan: Pan)?
    /// 끌 수 있다는 안내를 더 보이지 않아도 되는지.
    @Published var slid = false
    /// 누르지 않은 녹화에서 포인터가 머문 곳.
    lazy var rests: [ClickSpot] = raw.map { r in Pan.rests(r.track.spots.map { ($0.t, $0.x / r.track.width, $0.y / r.track.height) }, duration: duration) } ?? []
    /// 옆에 열린 패널. 한 번에 하나만 연다.
    @Published var side: Side? {
        didSet {
            guard side != oldValue else { return }
            switch side { case .zoom: unfold(.zoom); case .note: unfold(captionTab ? .caption : .note); case .face: unfold(.face); default: break }
        }
    }
    /// 다루는 줄. 줄이 많으면 이 줄만 제 높이로 보인다.
    @Published var lane: LaneKind?
    /// 누르고 있어 아직 펼치지 않은 줄.
    @Published var lifted: LaneKind?
    /// 줄을 모두 펼쳐 볼지.
    @Published var roomy = MovieModel.keptRoomy
    /// 조각 패널을 직접 닫았는지.
    var hushed = false
    /// 소리 패널에서 효과음을 고르고 있는지.
    @Published var choosing = false
    /// 소리 패널에서 펼친 줄.
    @Published var layer: Layer? { didSet { if let l = layer, l != oldValue { unfold(l == .voice ? .say : l == .music ? .music : .effect) } } }
    var showsBackdrop: Bool { side == .backdrop }
    /// 고친 포인터. 녹화한 그대로면 nil.
    @Published var look: PointerLook?
    /// 부드럽게 막대를 잡고 있는 동안에는 지나간 길을 보여 준다.
    @Published var smoothing = false
    /// 포인터에 맞춰 둔 줌.
    var pacing: (from: [Zoom], smooth: Double, to: [Zoom])?
    /// 포인터를 끌어 크기를 바꿔 보았으면 안내를 거둔다.
    @Published var sized = false
    let raw: PointerRaw?
    var lookTouch: Date?
    /// 포인터 없는 화면을 재생하고 있는지. 한 번 바꾸면 창을 닫을 때까지 그대로 두어 되돌릴 때마다 갈아 끼우지 않는다.
    private(set) var clean = false
    @Published var pictures = PictureStore.all()
    /// 화면과 소리가 멈춘 곳. 창을 열고 나서 천천히 찾는다.
    @Published private(set) var calm: [Calm] = []
    /// 제안을 가리키고 있으면 시간 줄에 자리를 비춘다.
    @Published var pointsCalm = false
    private var calmMap: CalmMap? { didSet { listen() } }
    private var looking: Task<Void, Never>?
    let presets = PresetStore.of(MovieModel.defaults), popup = PopupState(), renderer: Renderer
    /// 배경을 마지막으로 바꾼 때. 이어서 바꾸면 한 번에 취소된다.
    var stageTouch: Date?
    /// 점검할 때는 사용자의 설정을 건드리지 않는다.
    static var defaults: UserDefaults? = .standard
    private var observer: Any?
    private var rate: NSKeyValueObservation?
    private var work: Task<Void, Never>?
    private(set) var seeking = false
    /// 재생기를 바꿔 끼우면 늘어난다. 앞 재생기에 부탁한 이동은 끝나지 않을 수 있어 기다리지 않는다.
    private var turnNo = 0
    private let tracks: [AVAssetTrack], asset: AVURLAsset
    private var plan: [Clip] = []
    private var wanted: Double?
    /// 위치를 옮긴 뒤에 재생한다. 끝점에서 바로 재생하면 옮기기도 전에 끝나 버린다.
    private var playAfterSeek = false

    static func load(_ url: URL) async -> MovieModel? {
        let asset = AVURLAsset(url: url)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform), let least = try? await track.load(.minFrameDuration).seconds else { return nil }
        let sounds = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        for t in [track] + sounds { _ = try? await t.load(.timeRange, .preferredTransform) }
        let r = CGRect(origin: .zero, size: natural).applying(transform), size = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
        let poster = await poster(asset, duration: seconds, size: size)
        let raw = await PointerRaw.load(url)
        var channels: [Int] = []
        for t in sounds { channels.append(((try? await t.load(.formatDescriptions))?.first?.audioStreamBasicDescription).map { Int($0.mChannelsPerFrame) } ?? 0) }
        var note = MovieNote.work(url, duration: seconds), songs: [String: Song] = [:]
        for t in note?.tunes ?? [] { songs[t.file] = try? await Song.load(MusicStore.url(t.file)); MusicStore.touch(t.file) }
        if let t = note?.tunes, t.contains(where: { songs[$0.file] == nil }) { note?.tunes = t.filter { songs[$0.file] != nil }; HUD.show("넣었던 음악 파일을 찾을 수 없습니다") }
        for f in Set((note?.says ?? []).flatMap { [$0.file, $0.clean].compactMap { $0 } }) { songs[f] = try? await Song.load(MusicStore.url(f)); MusicStore.touch(f) }
        if let s = note?.says, s.contains(where: { songs[$0.file] == nil && $0.clean.flatMap { songs[$0] } == nil }) { note?.says = s.filter { songs[$0.file] != nil || $0.clean.flatMap { songs[$0] } != nil }; HUD.show("입혔던 목소리 파일을 찾을 수 없습니다") }
        for e in note?.effects ?? [] where songs[e.file] == nil { if let u = try? Effect.url(e.file) { songs[e.file] = try? await Song.load(u) }; if Chime.of(e.file) == nil { MusicStore.touch(e.file) } }
        if let e = note?.effects, e.contains(where: { songs[$0.file] == nil }) { note?.effects = e.filter { songs[$0.file] != nil }; HUD.show("넣었던 효과음 파일을 찾을 수 없습니다") }
        let m = MovieModel(url: url, asset: asset, duration: seconds, size: size, tracks: [track] + sounds, poster: poster, raw: raw, sounds: names(channels), voice: channels == [2, 1] ? 1 : channels == [1] ? 0 : nil, note: note, songs: songs)
        if least.isFinite, least > 0 { m.beat = min(0.1, max(1 / 60, least)) }
        return m
    }
    private init(url: URL, asset: AVURLAsset, duration: Double, size: CGSize, tracks: [AVAssetTrack], poster: CGImage, raw: PointerRaw?, sounds: [String], voice: Int?, note: MovieNote.Work?, songs: [String: Song]) {
        self.voice = voice; self.songs = songs
        self.sounds = sounds
        self.raw = raw
        renderer = Renderer(poster)
        self.url = url; self.size = size; hasSound = tracks.count > 1; self.tracks = tracks; self.asset = asset; self.duration = duration
        bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        reel = Reel(duration: duration, clips: note?.clips)
        let heard = Loudness.checked(note?.sound, count: sounds.count)
        levels = heard; loud = heard.map { $0 == 0 ? 1 : $0 }
        clicks = MovieNote.clicks(url)
        if let w = note { zoomOn = w.on; zooms = w.zooms; stage = w.stage ?? Stage(); panWork = w.pan ?? PanWork(); if raw != nil { look = w.pointer } }
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        face = note?.face ?? faceBase; notes = note?.notes ?? []; captions = note?.captions ?? []; captionLook = note?.captionLook ?? Self.lastCaption
        tunes = note?.tunes ?? []; if let v = tunes.first?.level, v > 0 { loudTune = v }
        effects = note?.effects ?? []; effectLevel = note?.effectLevel ?? 1; if effectLevel > 0 { loudEffect = effectLevel }
        says = note?.says ?? []; sayLevel = note?.sayLevel ?? 1; if sayLevel > 0 { loudSay = sayLevel }; polished = note?.raw != true
        watch()
        refresh(); hear()
        if facePlayer == nil { seat() }
        if trim.start > 0 { seek(reel.clips[0].start) }
        let moves = (raw?.track.spots.map(\.t) ?? []) + clicks.map(\.t), screen = raw?.screen
        looking = Task { [weak self] in
            await self?.loadThumbs(asset)
            let scan = Task.detached(priority: .utility) { await CalmMap.scan(url, screen: screen, duration: duration, moves: moves) }
            let map = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            if let self, !self.closed { self.calmMap = map; self.looked = true }
        }
        if let voice {
            let track = tracks[voice + 1]
            hearing = Task { [weak self] in
                let job = Task.detached(priority: .utility) { await CalmMap.volumes(asset, track).map { Speech.spans(CalmMap.loud($0)) } }
                let found = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                if let self, !self.closed { self.speech = found ?? []; self.listened = true; if self.tune != nil { self.hear() } }
            }
        } else { listened = true }
    }
    private(set) var looked = false, listened = false
    private var hearing: Task<Void, Never>?
    /// 소리를 끄거나 켜면 멈춘 곳도 달라진다.
    private func listen() { let told = says.map { Calm(start: $0.at, end: reel.source(reel.joined($0.at) + $0.length)) }, next = (calmMap?.spans(heard: levels.map { $0 > 0 }) ?? []).filter { c in !told.contains { $0.start < c.end && $0.end > c.start } }; if next != calm { calm = next } }
    /// 조각이나 빠르기가 바뀌었으면 이은 동영상으로 바꿔 끼운다. 보이던 장면은 새 장면이 준비될 때까지 남는다.
    @discardableResult func refresh() -> Bool {
        let bare = clean || raw != nil && (remakes || side == .pointer || side == .face)
        let sound = backing
        guard bare != clean || !(sound ?? Backing()).fits(placed ?? Backing()) || reel.plan.map({ [$0.start, $0.end, $0.rate] }) != plan.map({ [$0.start, $0.end, $0.rate] }) else { return false }
        let next = reel.plan, from = bare ? [raw!.video] + tracks.dropFirst() : tracks
        func build() throws -> AVAsset {
            if next.isEmpty, !bare, sound == nil { return asset }
            let film = try Reel.compose(from, next.isEmpty ? [Clip(start: 0, end: duration)] : next)
            if let sound { try Reel.lay(sound, { songs[$0]?.track }, into: film) }
            return film
        }
        guard let film = try? build() else { HUD.show("동영상을 이을 수 없습니다"); return false }
        let cut = next != plan
        plan = next; clean = bare; placed = sound
        pause(); unwatch()
        if cut || facePlayer == nil { seat() }
        let item = AVPlayerItem(asset: film)
        // 저장할 때 쓰는 spectral은 소리를 내기까지 0.06초쯤 더 걸려, 이어 재생할 때마다 앞소리가 빠진다.
        item.audioTimePitchAlgorithm = .timeDomain
        player = AVPlayer(playerItem: item)
        // 바꿔 끼우는 동안 옮기던 중이면 새 재생기에서 이어 옮긴다.
        turnNo += 1; if seeking { seeking = false; seek(time) }
        watch()
        hear()
        return true
    }
    /// 얼굴 영상도 같은 조각으로 이어 둔다.
    private func seat() {
        guard let f = raw?.face, let film = plan.isEmpty ? f.asset : try? Reel.compose([f.video], plan) else { return }
        let p = AVPlayer(playerItem: AVPlayerItem(asset: film))
        p.isMuted = true; p.actionAtItemEnd = .pause; p.automaticallyWaitsToMinimizeStalling = false
        facePlayer?.pause(); facePlayer = p
    }
    /// 화면과 얼굴의 때를 맞춘다. 재생 중에는 어긋난 만큼만 바로잡는다.
    func pair() {
        guard let f = facePlayer else { return }
        guard playing, player.rate != 0, player.timeControlStatus == .playing else { if f.rate != 0 { f.pause() }; return }
        let now = player.currentTime(), host = CMClockGetTime(CMClockGetHostTimeClock())
        guard f.rate == 0 || abs(f.currentTime().seconds - now.seconds) > 0.045 else { return }
        // 얼굴 영상이 먼저 끝났으면 마지막 장면에 둔다.
        if let d = f.currentItem?.duration.seconds, d.isFinite, now.seconds >= d - 0.05 { return }
        guard host.seconds - paired > 0.25, host.seconds >= rolls else { return }
        paired = host.seconds
        f.setRate(1, time: now, atHostTime: host)
    }
    private var paired = 0.0
    /// 재생이 시작되는 때.
    private var rolls = 0.0
    /// 화면을 기다리게 하지 않고 얼굴도 그때로 옮긴다.
    private func turn(to u: Double) { facePlayer?.seek(to: CMTime(seconds: u, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    /// 재생 중에 바꿔도 바로 들린다.
    private func hear() {
        listen()
        guard let item = player.currentItem else { return }
        // 놓인 자리는 재생하고 있는 동영상의 것을, 크기는 지금 것을 쓴다.
        var b = placed
        if b?.music != nil { guard let m = tune, let score else { return }; b?.music = .init(file: m.file, score: score, level: m.level) }
        b?.level = effectLevel
        // 다시 녹음하는 동안에는 바뀔 말이 들리지 않게 한다.
        b?.voiceLevel = take?.phase == .rolling ? 0 : sayLevel
        item.audioMix = Loudness.mix(item.asset.tracks(withMediaType: .audio), levels, music: b)
    }
    /// 녹음을 시작하거나 끝낼 때 소리를 다시 맞춘다.
    func hearTake() { hear() }
    /// 녹음하는 동안의 재생 위치.
    func show(_ t: Double) { if take != nil, time != t { sought = true; time = t } }
    private func unwatch() { if let observer { player.removeTimeObserver(observer) }; observer = nil; rate = nil }
    private func watch() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.seeking, self.take == nil { self.time = self.reel.source(max(0, t.seconds)) }
            }
        }
        // 끝점에서 저절로 멈춘 것도 버튼에 반영한다. 알림은 다른 스레드에서 올 수 있다.
        rate = player.observe(\.rate) { [weak self] _, _ in
            Task { @MainActor in if let self { self.playing = self.player.rate != 0 || self.playAfterSeek } }
        }
    }
    private func loadThumbs(_ asset: AVAsset) async {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 240, height: 120)
        // 기본값은 멀리 있는 첫 장면을 가져오기도 해서, 띠가 모두 같은 그림이 된다.
        let near = CMTime(seconds: duration / 60, preferredTimescale: 600)
        g.requestedTimeToleranceBefore = near; g.requestedTimeToleranceAfter = near
        for i in 0..<12 {
            guard !closed else { return }
            let t = CMTime(seconds: duration * (Double(i) + 0.5) / 12, preferredTimescale: 600)
            if let image = try? await g.image(at: t).image { thumbs.append(image) }
        }
    }
    func close() {
        recital?.cancel(); scribeWork?.cancel(); listening?.cancel(); finishWriting(); endEdit()
        facePlayer?.pause()
        sharpening?.cancel(); tow.run(0) { _ in false }
        looking?.cancel(); hearing?.cancel(); adding?.cancel()
        work?.cancel()
        pause()
        unwatch()
        closed = true
    }
    private(set) var closed = false

    // MARK: 재생

    func togglePlay() {
        if take != nil { recital?.finish(); return }
        finishWriting()
        if playing { rest(); return }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trim.end, preferredTimescale: 600)
        playing = true
        let now = reel.joined(time)
        if now < trim.start - 0.01 || now >= trim.end - 0.05 { seek(reel.clips[0].start) }
        if seeking { playAfterSeek = true } else { roll() }
    }
    /// 시작할 때를 정해 놓고 재생한다. 그냥 재생하면 소리를 준비한 만큼(0.1초쯤) 건너뛰어 시작해서, 멈췄다 이을 때마다 영상과 재생선이 앞으로 튄다.
    private func roll() {
        let p = player
        rolling?.cancel()
        // 막 바꿔 끼운 영상은 준비되기 전에 때를 정하면 움직이지 않는다.
        guard p.status == .readyToPlay, p.currentItem?.status == .readyToPlay else {
            rolling = Task { [weak self] in
                for _ in 0..<300 where p.status != .readyToPlay || p.currentItem?.status != .readyToPlay {
                    if p.currentItem?.status == .failed { break }
                    try? await Task.sleep(for: .milliseconds(10)); if Task.isCancelled { return }
                }
                guard let self, self.player === p, self.playing else { return }
                if p.currentItem?.status == .readyToPlay { self.start(p) } else { p.play() }
            }
            return
        }
        start(p)
    }
    private var rolling: Task<Void, Never>?
    private func start(_ p: AVPlayer) {
        // 소리가 나오기까지 0.06초쯤 걸린다. 더 짧으면 앞소리가 빠지고, 더 길면 늦게 움직이는 느낌이 난다.
        let host = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(value: 60, timescale: 1000))
        rolls = host.seconds
        // 준비되기 전에 끄면 그때까지의 자리 찾기가 끝나지 않아, 시작할 때만 끈다.
        p.automaticallyWaitsToMinimizeStalling = false
        p.setRate(1, time: .invalid, atHostTime: host)
    }
    /// 원본의 때로 옮긴다. 끄는 동안 요청이 밀리지 않도록 마지막 위치만 따라간다.
    func seek(_ t: Double) {
        let u = reel.joined(min(duration, max(0, t)))
        sought = true
        time = reel.isCut(t) ? reel.source(u) : min(duration, max(0, t))
        wanted = u
        guard !seeking else { return }
        seeking = true
        let no = turnNo
        Task {
            while let next = wanted {
                wanted = nil
                // 기다리지 않게 해 둔 재생기는 멈춘 채 옮기면 끝나지 않을 때가 있다.
                if player.rate == 0 { player.automaticallyWaitsToMinimizeStalling = true }
                turn(to: next)
                await player.seek(to: CMTime(seconds: next, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                guard no == turnNo else { return }
            }
            seeking = false
            if playAfterSeek { playAfterSeek = false; roll() } else { warm() }
        }
    }
    /// 끄는 중(beginEdit 뒤)에는 첫 조각 안에서만 당기고, 단추로 정하면 그 앞의 조각을 모두 버린다.
    func setStart(_ t: Double) {
        guard take == nil else { return }
        pause()
        if before != nil { reel.setStart(t) } else { edit { reel.dropBefore(t) } }
        seek(reel.clips[0].start)
    }
    func setEnd(_ t: Double) {
        guard take == nil else { return }
        pause()
        if before != nil { reel.setEnd(t) } else { edit { reel.dropAfter(t) } }
        seek(reel.clips.last!.end)
    }
    func stopPlaying() { if playing { rest() } }
    /// 멈추면서 다음 재생을 준비해 둔다. 화면이 바뀌지 않던 곳에서는 한 장면이 몇 초씩 이어지는데, 그 중간에서 바로 이으면
    /// 재생기가 다음 장면까지 건너뛴다. 보이는 자리를 미리 정확히 잡아 두면 누르자마자 그 자리에서 이어진다.
    private func rest() {
        pause()
        guard !closed, player.currentItem?.status == .readyToPlay else { return }
        let asked = sought; seek(reel.source(max(0, player.currentTime().seconds))); sought = asked
    }
    /// 멈춘 자리의 화면과 소리를 미리 읽어 둔다.
    private func warm() {
        let p = player
        guard !closed, !playing, !seeking, p.rate == 0, p.status == .readyToPlay, p.currentItem?.status == .readyToPlay else { return }
        p.automaticallyWaitsToMinimizeStalling = false
        p.preroll(atRate: 1)
    }
    private func pause() { rolling?.cancel(); playAfterSeek = false; player.pause(); playing = false }

    // MARK: 내보내기

    var changed: Bool { !reel.isWhole || quality != .original || levels.contains { $0 != 1 } || tune != nil || !effects.isEmpty || !says.isEmpty || !activeZooms.isEmpty || dressed.backdrop != nil || !notes.isEmpty || !burned.isEmpty || remakes }

    private func start(_ job: @escaping @MainActor () async throws -> Void) {
        guard progress == nil else { return }
        finishWriting(); pause()
        progress = 0
        work = Task {
            do { try await job() }
            catch is CancellationError { HUD.show("내보내기를 취소했습니다") }
            catch { if !Task.isCancelled { HUD.show("내보내기 실패: \(error.localizedDescription)") } }
            progress = nil
        }
    }
    func cancel() { work?.cancel() }

    /// 바뀐 것이 없으면 원본을, 있으면 새로 만든 파일을 돌려준다. 다 만든 뒤에만 보관함에 넣는다.
    func export() async throws -> URL {
        guard changed else { return url }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        // 돌려서 보여 주는 동영상은 바로 세워 놓고 글을 얹는다.
        let turned = !(notes.isEmpty && burned.isEmpty) && !tracks[0].preferredTransform.isIdentity ? Plate.clear(frame(quality)) : nil, plate = plate() ?? turned
        try await MovieExport.run(url, to: temp, trim: trim, quality: quality, muted: muted, levels: levels, zooms: joinedZooms, pan: pan, plan: reel.plan, plate: plate, pointer: pointerFilm, face: faceFilm, notes: noteFilm(card: plate?.card.size ?? frame(quality), space: ZoomPainter.film), music: backing) { [weak self] p in
            Task { @MainActor in if self?.progress != nil { self?.progress = p } }
        }
        let out = Library.newURL("mov")
        try FileManager.default.moveItem(at: temp, to: out)
        return out
    }
    private func sizes(_ out: URL) -> String {
        func text(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
        return out == url ? text(bytes) : "\(text(bytes)) → \(text((try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))"
    }
    func save() {
        start { [self] in
            let out = try await export()
            _ = try Library.saveToDesktop(out)
            HUD.show("데스크탑에 저장했습니다 (\(sizes(out)))")
        }
    }
    func copy() {
        start { [self] in
            let out = try await export()
            Library.copyToPasteboard(out)
            HUD.show("복사했습니다 (\(sizes(out)))")
        }
    }
    func gif() {
        start { [self] in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(UUID().uuidString).gif")
            defer { try? FileManager.default.removeItem(at: temp) }
            let source = url, range = trim, zooms = joinedZooms, pan = pan, plan = reel.plan, plate = gifPlate(), pointer = pointerFilm, face = faceFilm, k = min(1, 960 / size.width)
            let notes = noteFilm(card: plate?.card.size ?? CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded()), space: CGColorSpace(name: CGColorSpace.sRGB)!)
            let task = Task.detached { try await GIF.convert(source, to: temp, trim: range, zooms: zooms, pan: pan, plan: plan, plate: plate, pointer: pointer, face: face, notes: notes) }
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            let out = Library.newURL("gif")
            try FileManager.default.moveItem(at: temp, to: out)
            QuickAccess.shared.show(out)
        }
    }
}

struct MovieEditorView: View {
    @ObservedObject var model: MovieModel
    @ObservedObject var bar = TitleBar()
    var room: PanelRoom?, tip: MovieModel.Side?
    @LocalState private var strip: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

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
            .overlay { TakeStage(model: model) }
            Divider().opacity(desk ? 1 : 0)
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 8) {
                        PlayButton(model: model)
                        if model.lanes.count > 2 { FoldButton(model: model).disabled(model.progress != nil || model.take != nil).transition(.opacity) }
                    }.zIndex(1)
                    VStack(spacing: 8) {
                        MovieTimeline(model: model).frame(height: 48)
                            .background(alignment: .top) { TimeInfo(model: model, grip: MovieTimeline.grip) }
                            .background { GeometryReader { g in Color.clear.onAppear { model.strip = g.frame(in: .named("movie")) }.onChange(of: g.frame(in: .named("movie"))) { _, r in model.strip = r } } }
                        if !model.lanes.isEmpty { LaneShelf(model: model, grip: MovieTimeline.grip).transition(.opacity.combined(with: .offset(y: still ? 0 : -8))) }
                    }
                    .allowsHitTesting(model.take == nil)
                    .modifier(StripEdges(model: model, width: strip))
                    .background { StripGestures(model: model).padding(.top, -Perch.room).padding(.bottom, -StripFoot.height) }
                    .padding(.bottom, StripFoot.height).overlay(alignment: .bottom) { StripFoot(model: model) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { strip = $0; model.sharpen($0) }
                    .onChange(of: model.time) { old, new in model.chase(old, new, strip) }
                }
            }.padding(.horizontal, 14).padding(.top, 14 + Perch.room - 8).background { MovieKeys(model: model) }
            .animation(still ? nil : .snappy(duration: 0.24), value: model.lanes).animation(still ? nil : .snappy(duration: 0.24), value: [model.openLane.map { "\($0)" } ?? "", model.roomy ? "+" : "-"])
            }
                if let side = model.side {
                    // 다른 패널로 바꿀 때는 자리는 그대로 두고 내용만 겹치며 바뀐다.
                    ZStack(alignment: .top) {
                        switch side {
                        case .backdrop:
                            BackdropPanel(editor: model, presets: model.presets, close: { model.toggle(.backdrop) }, needs: { if model.side == .backdrop { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .pointer:
                            PointerPanel(model: model, close: { model.toggle(.pointer) }, needs: { if model.side == .pointer { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .zoom:
                            ZoomPanel(model: model, close: { model.toggle(.zoom) }, needs: { if model.side == .zoom { room?.fit(content: $0 + 47) } }).transition(.opacity)
                        case .note:
                            NotePanel(model: model, close: { model.toggle(.note) }, needs: { if model.side == .note { room?.fit(content: $0 + 47) } }).transition(.opacity)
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
    private var hintsNote: Bool { model.side == .note && !model.noted && !model.playing && model.writing == nil && model.pickedWords.map { model.time >= $0.start && model.time < $0.end } == true }
    private var slides: Bool { model.canPan && !model.slid && model.side == .backdrop && !(model.canSeat && !model.seated) }
    /// 배경을 다룰 때는 이미지 편집기처럼 회색 작업대에 올린다. 검은 자리는 어두운 배경과 섞여 어디까지 저장되는지 알기 어렵다.
    private var desk: Bool { model.showsBackdrop || model.dressed.backdrop != nil }
    /// 이미지 편집 창과 같은 자리에 내보내기만 둔다. 고치는 일은 오른쪽 줄과 아래에 있다.
    private var toolbar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            Picker("화질", selection: $model.quality) { ForEach(MovieExport.Quality.allCases) { Text(label($0)).tag($0) } }
                .labelsHidden().fixedSize().help("용량을 줄이려면 '작게'를 고르세요").padding(.trailing, 4)
            if let p = model.progress {
                ProgressView(value: p > 0 ? p : nil).frame(width: 110).padding(.horizontal, 6)
                Button("취소") { model.cancel() }.keyboardShortcut(.cancelAction)
            } else {
                Button { model.gif() } label: { Text("GIF").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.8)).frame(width: 38, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("남길 구간을 GIF로 만들기")
                icon("doc.on.doc") { model.copy() }.keyboardShortcut("c").help("복사 (⌘C)").accessibilityLabel("복사")
                Button { model.save() } label: { Text("저장").font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 28).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0)).keyboardShortcut("s").help("저장 (⌘S)")
                    .foregroundStyle(.white).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 6)
            }
        }
        .padding(.leading, bar.leading).padding(.trailing, 12).frame(height: TitleBar.height)
        .background(WindowDragArea())
    }
    private func icon(_ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.accentColor : .primary.opacity(0.8)).frame(width: 32, height: 28).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: on ? 0.09 : 0, tint: .primary))
    }
    private func label(_ q: MovieExport.Quality) -> String {
        let s = model.frame(q)
        return "\(q.rawValue) (\(Int(s.width))×\(Int(s.height)))"
    }
}
