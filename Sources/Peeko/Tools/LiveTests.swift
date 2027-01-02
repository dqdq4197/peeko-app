@testable import PeekoCore
import AppKit

/// 실제 창을 띄워 보는 점검. `--scroll-test 폴더`처럼 실행할 때만 돈다.
extension AppDelegate {
    func runLiveTests(_ args: [String], menu: NSMenu) {
        AppWindows.docked = false; Cue.silent = !args.contains("--cue-try")
        if let i = args.firstIndex(of: "--update-test"), i + 1 < args.count {
            Task { await UpdateTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--record-test"), i + 1 < args.count {
            Task { await RecordTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--cue-try"), i + 1 < args.count {
            Task { await CueTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--voice-try"), i + 2 < args.count {
            Task { await VoiceTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), pid: pid_t(args[i + 2]) ?? 0); exit(0) }
        }
        if let i = args.firstIndex(of: "--window-film"), i + 1 < args.count {
            Task { await WindowTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--pace-try"), i + 1 < args.count {
            Task { await PaceTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--record-load-test"), i + 1 < args.count {
            Task { await RecordTest.load(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--scroll-test"), i + 1 < args.count {
            Task { await ScrollTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--next-test"), i + 1 < args.count {
            Task { await SelectionTest.next(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--pin-test"), i + 1 < args.count {
            Task { await PinTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--ocr-test"), i + 1 < args.count {
            Task { await OCRTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--front-test"), i + 1 < args.count {
            Task { await FrontTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--window-test"), i + 1 < args.count {
            Task { await WindowStyleTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--settings-test"), i + 1 < args.count {
            Task { await SettingsTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--history-test"), i + 1 < args.count {
            Task { await HistoryTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--rescue-test"), i + 1 < args.count {
            Task { await RescueTest.record(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)) }
        }
        if let i = args.firstIndex(of: "--notch-test"), i + 1 < args.count {
            Task { await IslandTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--reel-test"), i + 1 < args.count {
            Task { await ReelTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--caption-test"), i + 1 < args.count {
            Task { await CaptionTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--voice-test"), i + 1 < args.count {
            Task { await VoiceTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--eye-test"), i + 2 < args.count {
            Task { await EyeTest.live(dir: URL(fileURLWithPath: args[i + 1]), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--load-test"), i + 2 < args.count {
            Task { await LoadTest.live(dir: URL(fileURLWithPath: args[i + 1]), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--load-save"), i + 3 < args.count {
            Task { await LoadTest.save(dir: URL(fileURLWithPath: args[i + 1]), movie: URL(fileURLWithPath: args[i + 2]), minutes: Double(args[i + 3]) ?? 3); exit(0) }
        }
        if let i = args.firstIndex(of: "--beat-test"), i + 2 < args.count {
            Task { await BeatTest.live(dir: URL(fileURLWithPath: args[i + 1]), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--play-test"), i + 2 < args.count {
            Task { await PlayTest.live(dir: URL(fileURLWithPath: args[i + 1]), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--effect-test"), i + 1 < args.count {
            Task { await EffectTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--camera-look-test"), i + 1 < args.count {
            Task { await CameraTest.look(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--camera-test"), i + 1 < args.count {
            Task { await CameraTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--face-test"), i + 1 < args.count {
            Task { await FaceTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--pointer-test"), i + 1 < args.count {
            Task { await PointerShowTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--snap-test"), i + 1 < args.count {
            Task { await SnapTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--sheet-test"), i + 2 < args.count {
            Task { await SheetTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--size-try"), i + 3 < args.count {
            Task { await SizeTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2]), upTo: Double(args[i + 3]) ?? 60); exit(0) }
        }
        if let i = args.firstIndex(of: "--size-look"), i + 2 < args.count {
            Task { await SizeTry.look(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--join-try"), i + 4 < args.count {
            Task { await JoinTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movies: args[(i + 2)...(i + 4)].map { URL(fileURLWithPath: $0) }); exit(0) }
        }
        if let i = args.firstIndex(of: "--crop-try"), i + 2 < args.count {
            Task { await CropTry.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--show-film"), i + 3 < args.count {
            Task { await ShowFilm.run(args[i + 3], dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), frames: URL(fileURLWithPath: args[i + 2], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--zoom-test"), i + 2 < args.count {
            Task { await ZoomTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--try-test"), i + 2 < args.count {
            Task { await TryTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), tool: args[i + 2]); exit(0) }
        }
        if let i = args.firstIndex(of: "--editor-test"), i + 1 < args.count {
            Task { await EditorTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--move-test"), i + 1 < args.count {
            Task { await MoveTest.live(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--bar-test"), i + 2 < args.count {
            Task { await TitleBarTest.run(dir: URL(fileURLWithPath: args[i + 1], isDirectory: true), movie: URL(fileURLWithPath: args[i + 2])); exit(0) }
        }
        if let i = args.firstIndex(of: "--menu-test"), i + 1 < args.count {
            Task { await MenuIcon.look(menu, dir: URL(fileURLWithPath: args[i + 1], isDirectory: true)); exit(0) }
        }
        if let i = args.firstIndex(of: "--privacy-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            Task { await PrivacyTest.run(dir: dir) { print("\($1 ? "PASS" : "FAIL")  \($0)  \($2)") }; exit(0) }
        }
        // 손으로 눌러 볼 때 쓴다. 옛 자료와 보관함은 건드리지 않고 폴더 안의 이미지를 카드로 띄운 채 켜 둔다.
        if let i = args.firstIndex(of: "--hands-test"), i + 1 < args.count {
            let files = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: args[i + 1], isDirectory: true), includingPropertiesForKeys: nil)) ?? []
            files.filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }.forEach { QuickAccess.shared.show($0) }
            Shelf.folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        }
        if let i = args.firstIndex(of: "--card-test"), i + 1 < args.count {
            Task { let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true); await CardTest.look(dir: dir); await CardTest.screens(dir: dir); exit(0) }
        }
    }
}
