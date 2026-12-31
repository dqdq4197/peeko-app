import AppIntents
import AppKit
import UniformTypeIdentifiers

/// 단축어 앱에서 쓰는 동작. 이름과 설명은 빌드할 때 Release/intents.sh가 뽑아 앱에 넣으므로, 여기에는 바뀌지 않는 글만 쓴다.
@MainActor
enum IntentDoor {
    /// 단축어가 꺼져 있던 앱을 켰으면 준비를 마칠 때까지 기다린다.
    static func open(_ book: UrlBook? = nil) async throws {
        for _ in 0..<200 where (NSApp.delegate as? AppDelegate)?.early != nil { try await Moment.wait(0.05) }
        guard (book ?? .shared).on else { throw CaptureError(L("Peeko 설정의 일반에서 '다른 앱의 요청 받기'를 켜 주세요.")) }
    }
    static func screen() throws {
        guard Capture.ensurePermission() else { throw CaptureError(L("Peeko에 화면 기록 권한이 필요합니다.")) }
    }
    /// 사용자가 화면에서 고르지 않아도 끝나는 일은 처음에 묻는다. 내려받은 단축어가 화면을 몰래 가져가지 못하게 한다.
    static func ask(_ url: String, _ title: String, _ gate: UrlGate? = nil) async throws {
        guard await (gate ?? .shared).ask(.init(title: title, url: url, key: nil, run: {})) else { throw CaptureError(L("\(title)를 허용하지 않았습니다.")) }
    }
    static func file(_ url: URL) -> IntentFile { IntentFile(fileURL: url, filename: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)) }
    /// 단축어가 건넨 파일은 곧 사라질 수 있어 보관함에 옮겨 적는다.
    static func keep(_ f: IntentFile) throws -> URL {
        let ext = (f.filename as NSString).pathExtension.lowercased(), kind = ext.isEmpty ? f.type?.preferredFilenameExtension ?? "" : ext
        let type = UTType(filenameExtension: kind), movie = MovieEditor.canOpen(URL(fileURLWithPath: "/a.\(kind)"))
        guard movie || type?.conforms(to: .image) == true else { throw CaptureError(L("이미지나 동영상만 열 수 있습니다.")) }
        let to = Library.newURL(kind)
        if let from = f.fileURL {
            let scoped = from.startAccessingSecurityScopedResource(); defer { if scoped { from.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: from, to: to)
        } else { try f.data.write(to: to) }
        return to
    }
}

enum ShotKind: String, AppEnum {
    case area, window, screen
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "캡처할 곳"
    static let caseDisplayRepresentations: [ShotKind: DisplayRepresentation] = [.area: "영역", .window: "창", .screen: "전체 화면"]
}
enum FilmKind: String, AppEnum {
    case area, screen
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "녹화할 곳"
    static let caseDisplayRepresentations: [FilmKind: DisplayRepresentation] = [.area: "영역이나 창", .screen: "전체 화면"]
}

struct ShotIntent: AppIntent {
    static let title: LocalizedStringResource = "화면 캡처"
    static let description = IntentDescription("화면을 찍어 다음 동작에 이미지로 넘깁니다. 캡처 기록에도 남습니다.")
    @Parameter(title: "캡처할 곳", default: .area) var kind: ShotKind
    static var parameterSummary: some ParameterSummary { Summary("\(\.$kind) 캡처") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        try await IntentDoor.open(); try IntentDoor.screen()
        if kind == .screen { try await IntentDoor.ask("capture-fullscreen", L("전체 화면 캡처")) }
        let shot = switch kind {
        case .area: try await Actions.shootArea(copies: false)
        case .window: try await Actions.shootWindow(copies: false)
        case .screen: try await Actions.shootScreen(PointerSnap.take())
        }
        switch shot {
        case let .file(url): return .result(value: IntentDoor.file(url))
        case .cancelled: throw CaptureError(L("캡처를 취소했습니다."))
        case .none: throw CaptureError(L("캡처를 저장하지 못했습니다."))
        }
    }
}

struct ReadIntent: AppIntent {
    static let title: LocalizedStringResource = "화면의 텍스트 읽기"
    static let description = IntentDescription("고른 영역의 글자와 QR 코드를 읽어 다음 동작에 텍스트로 넘깁니다. 이 Mac 안에서만 읽습니다.")
    @Parameter(title: "줄바꿈 그대로", default: true) var breaks: Bool

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        try await IntentDoor.open(); try IntentDoor.screen()
        guard let image = try await Actions.areaToRead() else { throw CaptureError(L("텍스트 읽기를 취소했습니다.")) }
        return .result(value: try await OCR.read(image).text(breaks: breaks))
    }
}

struct FilmIntent: AppIntent {
    static let title: LocalizedStringResource = "화면 녹화 시작"
    static let description = IntentDescription("녹화가 시작되면 다음 동작으로 넘어갑니다. '화면 녹화 끝내기'로 동영상을 받습니다.")
    @Parameter(title: "녹화할 곳", default: .area) var kind: FilmKind
    static var parameterSummary: some ParameterSummary { Summary("\(\.$kind) 녹화 시작") }

    @MainActor func perform() async throws -> some IntentResult {
        try await IntentDoor.open(); try IntentDoor.screen()
        guard Recorder.current == nil else { throw CaptureError(L("이미 녹화 중입니다.")) }
        if kind == .screen { try await IntentDoor.ask("record-screen", L("전체 화면 녹화")); await Actions.filmScreen() } else { try await Actions.filmArea() }
        guard let r = Recorder.current, r.ready else { throw CaptureError(Recorder.trouble ?? L("녹화를 취소했습니다.")) }
        return .result()
    }
}

struct FilmEndIntent: AppIntent {
    static let title: LocalizedStringResource = "화면 녹화 끝내기"
    static let description = IntentDescription("녹화를 끝내고 다음 동작에 동영상으로 넘깁니다.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        try await IntentDoor.open()
        guard Recorder.current != nil else { throw CaptureError(L("녹화하고 있지 않습니다.")) }
        try await IntentDoor.ask("record-screen", L("녹화 중지"))
        guard let r = Recorder.current, let url = await r.stop() else { throw CaptureError(L("녹화를 저장하지 못했습니다.")) }
        return .result(value: IntentDoor.file(url))
    }
}

struct EditIntent: AppIntent {
    static let title: LocalizedStringResource = "Peeko로 열기"
    static let description = IntentDescription("이미지나 동영상을 편집 창에서 엽니다. 원본은 그대로 둡니다.")
    @Parameter(title: "파일", supportedTypeIdentifiers: ["public.image", "public.movie"]) var file: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Peeko로 \(\.$file) 열기") }

    @MainActor func perform() async throws -> some IntentResult {
        try await IntentDoor.open()
        let url = try IntentDoor.keep(file)
        if MovieEditor.canOpen(url) { MovieEditor.open(url) } else if !AnnotateWindow.open(url) { throw CaptureError(L("이미지를 열 수 없습니다.")) }
        return .result()
    }
}

/// 단축어를 따로 만들지 않아도 단축어 앱과 Spotlight에 나온다.
struct PeekoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShotIntent(), phrases: ["\(.applicationName) 화면 캡처"], shortTitle: "화면 캡처", systemImageName: "camera.viewfinder")
        AppShortcut(intent: ReadIntent(), phrases: ["\(.applicationName) 텍스트 읽기"], shortTitle: "화면의 텍스트 읽기", systemImageName: "text.viewfinder")
        AppShortcut(intent: FilmIntent(), phrases: ["\(.applicationName) 화면 녹화 시작"], shortTitle: "화면 녹화 시작", systemImageName: "record.circle")
        AppShortcut(intent: FilmEndIntent(), phrases: ["\(.applicationName) 화면 녹화 끝내기"], shortTitle: "화면 녹화 끝내기", systemImageName: "stop.circle")
    }
}
