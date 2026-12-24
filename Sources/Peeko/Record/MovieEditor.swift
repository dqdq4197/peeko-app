import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 동영상의 앞뒤를 자르고 용량을 줄이는 창.
@MainActor
final class MovieEditor: NSObject, NSWindowDelegate {
    private(set) static var open: [URL: MovieEditor] = [:]
    static let types: [UTType] = [.quickTimeMovie, .mpeg4Movie]
    static func canOpen(_ url: URL) -> Bool { ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) }

    private let window: NSWindow
    let model: MovieModel
    private let bar = TitleBar()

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
        let visible = NSScreen.main!.visibleFrame, k = min(1, 900 / max(1, model.size.width), 520 / max(1, model.size.height))
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: min(visible.width * 0.9, max(720, model.size.width * k)),
                                              height: min(visible.height * 0.9, max(240, model.size.height * k) + 165)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = model.url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: 720, height: 380)
        bar.attach(window, content: MovieEditorView(model: model, bar: bar))
        window.center()
        AppWindows.present(window)
    }
    func windowWillClose(_ notification: Notification) {
        bar.detach()
        model.close()
        Self.open[model.url] = nil
        AppWindows.closed(window)
    }
}

@MainActor
final class MovieModel: ObservableObject {
    let url: URL, size: CGSize, bytes: Int, hasSound: Bool
    let player: AVPlayer
    @Published private(set) var trim: Trim
    @Published private(set) var time = 0.0
    @Published private(set) var playing = false
    @Published private(set) var thumbs: [CGImage] = []
    @Published var quality = MovieExport.Quality.original
    @Published var muted = false { didSet { player.isMuted = muted } }
    /// 내보내는 중이면 0~1.
    @Published private(set) var progress: Double?
    /// 녹화하면서 누른 곳. 다른 앱의 동영상에는 없다.
    let clicks: [ClickSpot]
    @Published var zoomOn = false
    @Published var zooms: [Zoom] = []
    @Published var picked: UUID?
    /// 한 번 맞춰 보았으면 끌어 보라는 안내를 거둔다.
    @Published var aimed = false
    /// 줌 칸을 끌기 시작할 때의 재생 위치.
    var anchor: Double?
    @Published var done: [MovieNote.Work] = []
    @Published var undone: [MovieNote.Work] = []
    var before: MovieNote.Work?
    private var observer: Any?
    private var rate: NSKeyValueObservation?
    private var work: Task<Void, Never>?
    private var seeking = false
    private var wanted: Double?
    /// 위치를 옮긴 뒤에 재생한다. 끝점에서 바로 재생하면 옮기기도 전에 끝나 버린다.
    private var playAfterSeek = false

    static func load(_ url: URL) async -> MovieModel? {
        let asset = AVURLAsset(url: url)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let sound = (try? await asset.loadTracks(withMediaType: .audio).isEmpty) == false
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        return MovieModel(url: url, asset: asset, duration: seconds, size: CGSize(width: abs(r.width), height: abs(r.height)), hasSound: sound)
    }
    private init(url: URL, asset: AVURLAsset, duration: Double, size: CGSize, hasSound: Bool) {
        self.url = url; self.size = size; self.hasSound = hasSound
        bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        trim = Trim(duration: duration)
        clicks = MovieNote.clicks(url)
        if let w = MovieNote.work(url, duration: duration) { zoomOn = w.on; zooms = w.zooms }
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.seeking { self.time = min(self.trim.duration, max(0, t.seconds)) }
            }
        }
        // 끝점에서 저절로 멈춘 것도 버튼에 반영한다. 알림은 다른 스레드에서 올 수 있다.
        rate = player.observe(\.rate) { [weak self] _, _ in
            Task { @MainActor in if let self { self.playing = self.player.rate != 0 || self.playAfterSeek } }
        }
        Task { [weak self] in await self?.loadThumbs(asset) }
    }
    private func loadThumbs(_ asset: AVAsset) async {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 240, height: 120)
        for i in 0..<12 {
            guard observer != nil else { return }
            let t = CMTime(seconds: trim.duration * (Double(i) + 0.5) / 12, preferredTimescale: 600)
            if let image = try? await g.image(at: t).image { thumbs.append(image) }
        }
    }
    func close() {
        endEdit()
        work?.cancel()
        pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        rate = nil
    }

    // MARK: 재생

    func togglePlay() {
        if playing { pause(); return }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trim.end, preferredTimescale: 600)
        playing = true
        if time < trim.start - 0.01 || time >= trim.end - 0.05 { seek(trim.start) }
        if seeking { playAfterSeek = true } else { player.play() }
    }
    /// 끄는 동안 요청이 밀리지 않도록 마지막 위치만 따라간다.
    func seek(_ t: Double) {
        let t = min(trim.duration, max(0, t))
        time = t
        wanted = t
        guard !seeking else { return }
        seeking = true
        Task {
            while let next = wanted {
                wanted = nil
                await player.seek(to: CMTime(seconds: next, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            seeking = false
            if playAfterSeek { playAfterSeek = false; player.play() }
        }
    }
    func setStart(_ t: Double) { pause(); trim.setStart(t); seek(trim.start) }
    func setEnd(_ t: Double) { pause(); trim.setEnd(t); seek(trim.end) }
    func stopPlaying() { if playing { pause() } }
    private func pause() { playAfterSeek = false; player.pause(); playing = false }

    // MARK: 내보내기

    var changed: Bool { !trim.isFull || quality != .original || (muted && hasSound) || !activeZooms.isEmpty }

    private func start(_ job: @escaping @MainActor () async throws -> Void) {
        guard progress == nil else { return }
        pause()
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
        try await MovieExport.run(url, to: temp, trim: trim, quality: quality, muted: muted, zooms: activeZooms) { [weak self] p in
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
            let source = url, range = trim, zooms = activeZooms
            let task = Task.detached { try await GIF.convert(source, to: temp, trim: range, zooms: zooms) }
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
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            MovieStage(model: model, aiming: model.canAim).background(.black)
                .overlay(alignment: .bottom) {
                    if model.canAim, !model.aimed {
                        Label("끌어서 보여 줄 곳 맞추기", systemImage: "hand.draw").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 30).background(.black.opacity(0.62), in: Capsule()).padding(.bottom, 14)
                            .allowsHitTesting(false).transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: model.canAim && !model.aimed)
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").frame(width: 18, height: 18) }
                        .keyboardShortcut(.space, modifiers: []).help("재생/일시정지 (Space)").accessibilityLabel(model.playing ? "일시정지" : "재생").frame(height: 48)
                    VStack(spacing: 8) {
                        MovieTimeline(model: model).frame(height: 48)
                        if model.zoomOn { ZoomLane(model: model, grip: MovieTimeline.grip).transition(.opacity.combined(with: .offset(y: still ? 0 : -8))) }
                    }
                }
                HStack(spacing: 8) {
                    Text("\(clock(model.time))  /  \(clock(model.trim.length))").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .help("현재 위치 / 남길 길이").fixedSize()
                    Button("여기부터") { model.setStart(model.time) }.keyboardShortcut("[", modifiers: []).help("지금 위치를 시작점으로 ([)")
                    Button("여기까지") { model.setEnd(model.time) }.keyboardShortcut("]", modifiers: []).help("지금 위치를 끝점으로 (])")
                    Spacer(minLength: 0)
                    ZoomControls(model: model)
                }
            }.padding(14)
            .animation(still ? nil : .snappy(duration: 0.24), value: model.zoomOn)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
    /// 이미지 편집 창과 같은 자리에 내보내기를 둔다. 아래에는 자르는 일만 남는다.
    private var toolbar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            Picker("화질", selection: $model.quality) { ForEach(MovieExport.Quality.allCases) { Text(label($0)).tag($0) } }
                .labelsHidden().fixedSize().help("용량을 줄이려면 '작게'를 고르세요").padding(.trailing, 4)
            icon(model.muted ? "speaker.slash.fill" : "speaker.wave.2", on: model.muted) { model.muted.toggle() }
                .disabled(!model.hasSound).help(model.hasSound ? "소리 빼기" : "소리가 없는 동영상").accessibilityLabel("소리 빼기").accessibilityAddTraits(model.muted ? .isSelected : [])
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
        let s = q.size(model.size)
        return "\(q.rawValue) (\(Int(s.width))×\(Int(s.height)))"
    }
    private func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }
}

/// 썸네일 띠. 양쪽 손잡이로 자르고, 가운데를 끌면 위치를 옮긴다.
private struct MovieTimeline: View {
    @ObservedObject var model: MovieModel
    @LocalState private var target: Target?
    private enum Target { case start, end, head }
    static let grip: CGFloat = 12
    private var grip: CGFloat { Self.grip }

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), h = g.size.height
            let x = { (t: Double) in grip + span * CGFloat(t / model.trim.duration) }
            let a = x(model.trim.start), b = x(model.trim.end)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(model.thumbs.indices, id: \.self) { i in
                        Image(decorative: model.thumbs[i], scale: 1).resizable().scaledToFill().frame(width: span / 12, height: h).clipped()
                    }
                }.frame(width: span, height: h, alignment: .leading).background(.quaternary).offset(x: grip)
                Rectangle().fill(.black.opacity(0.6)).frame(width: a - grip, height: h).offset(x: grip)
                Rectangle().fill(.black.opacity(0.6)).frame(width: grip + span - b, height: h).offset(x: b)
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3).frame(width: b - a + grip * 2, height: h).offset(x: a - grip)
                handle("chevron.compact.left", h).offset(x: a - grip)
                handle("chevron.compact.right", h).offset(x: b)
                if model.zoomOn {
                    ForEach(model.clicks.indices, id: \.self) { i in
                        Circle().fill(Color(red: 0.98, green: 0.76, blue: 0.18)).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).shadow(color: .black.opacity(0.35), radius: 1.5)
                            .frame(width: 9, height: 9).offset(x: x(model.clicks[i].t) - 4.5, y: h / 2 - 4.5)
                    }.transition(.opacity)
                }
                Capsule().fill(.white).frame(width: 3, height: h + 6).shadow(radius: 2).offset(x: x(model.time) - 1.5, y: -3)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let t = Double((v.location.x - grip) / span) * model.trim.duration
                if target == nil {
                    let s = v.startLocation.x
                    target = s < a + 3 && s > a - grip - 6 ? .start : s > b - 3 && s < b + grip + 6 ? .end : .head
                }
                switch target! {
                case .start: model.setStart(t)
                case .end: model.setEnd(t)
                case .head: model.seek(t)
                }
            }.onEnded { _ in target = nil })
        }
        .disabled(model.progress != nil)
        .accessibilityElement()
        .accessibilityLabel("남길 구간")
        .accessibilityValue(String(format: "%.1f초부터 %.1f초까지", model.trim.start, model.trim.end))
    }
    private func handle(_ symbol: String, _ h: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            .frame(width: grip, height: h).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 5))
    }
}
