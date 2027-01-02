@testable import PeekoCore
import AppKit
import AVFoundation
import SwiftUI

/// 화면 권한 없이 핵심 로직을 확인한다: Peeko --self-test [결과 폴더]
enum SelfTest {
    static var still: Bool { Motion.still }
    /// 가상 컴퓨터인지. 그래픽 가속이 없어 빠르기를 같은 기준으로 재지 않는다.
    /// 인텔용을 Apple 칩에서 번역해 돌릴 때도 같다. 글자 인식이 다르고, 빠르기도 실제 인텔 Mac의 빠르기가 아니다.
    static let virtual: Bool = ProcessInfo.processInfo.environment["PEEKO_SLOW"] != nil || ["kern.hv_vmm_present", "sysctl.proc_translated"].contains { var v: Int32 = 0, n = MemoryLayout<Int32>.size; return sysctlbyname($0, &v, &n, nil, 0) == 0 && v == 1 }

    /// 빠르기 기준. 빠르기는 앱이 맞게 움직이는지와 다른 물음이다. 진짜 Mac에서만 따지고, 가상 컴퓨터에서는 잰 값만 남긴다.
    /// 얼마나 빠른지는 그 순간 그 컴퓨터에 달렸으므로, 여기서 떨어진 것이 배포를 막지 않는다. 푸시하기 전에 이 Mac에서 본다.
    nonisolated static func slack(_ limit: Double) -> Double { virtual ? .infinity : limit }
    /// 될 때까지 기다리는 횟수. 되면 바로 넘어가므로 느린 컴퓨터에서만 오래 기다린다.
    nonisolated static func patient(_ n: Int) -> Int { virtual ? n * 10 : n }

    /// 재생이 to초(이은 때)에 닿을 때까지 본다. 재생기는 컴퓨터의 시계로 흐르므로, 정한 만큼 기다리면 느린 Mac에서는 그사이 끝까지 가 버린다.
    @MainActor static func play(_ m: MovieModel, to: Double) async {
        for _ in 0..<patient(600) where m.playing && m.reel.joined(m.time) < to { await Moment.pass(16) }
    }
    /// 그렇게 될 때까지 본다. 많아야 ms만큼 기다린다. 화면 밖의 창에는 화면이 넘어가는 신호가 오지 않으므로 tick으로 직접 넘긴다.
    @MainActor static func until(_ ms: Int, tick: () -> Void = {}, _ ok: () -> Bool) async { for _ in 0..<(ms / 16) where !ok() { tick(); await Moment.pass(16) } }

    /// 글자 찾기가 끝나기를 기다린다. macOS의 글자 인식은 코어 수만큼 한꺼번에 돌면 서로 기다리다 영영 멈춘다.
    /// 코어가 셋뿐인 GitHub의 Mac에서는 편집기 셋이 겹치기만 해도 그렇다.
    @MainActor static func reading(_ e: Editor) async {
        for _ in 0..<patient(200) where e.textLines == nil { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// 흉내 낸 마우스를 SwiftUI가 받는 환경인지. 화면이 쉬고 있거나 화면이 없는 컴퓨터에서는 macOS가 전하지 않아,
    /// 우리 화면과 상관없는 네모 하나로 먼저 알아본다.
    @MainActor static func hovers() async -> Bool {
        final class Seen { var n = 0 }
        let seen = Seen(), v = NSHostingView(rootView: Color.gray.frame(width: 80, height: 80).onHover { if $0 { seen.n += 1 } })
        let w = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 80, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = v; w.orderFrontRegardless(); defer { w.close() }
        for _ in 0..<patient(5) where seen.n == 0 {
            try? await Task.sleep(for: .milliseconds(100))
            if let e = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 40, y: 40), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { v.mouseMoved(with: e) }
        }
        if seen.n == 0 { print("INFO  이 환경에서는 macOS가 흉내 낸 마우스를 전하지 않음") }
        return seen.n > 0
    }

    /// 걸리는 때(초). 묶음을 비슷한 길이로 나누는 데만 쓰므로 정확하지 않아도 된다. 여기에 없으면 1초로 친다. 끝에 나오는 TIME 줄을 보고 고친다.
    static let costs: [String: Double] = [
        "voice": 38, "glance": 28, "scroll": 25, "sheet": 23, "reel": 23, "stretch": 22, "deck": 19, "shuttle": 24, "swell": 12, "show": 19, "lanes": 19, "tone": 16, "face": 15, "note": 14, "sign": 30, "signcut": 30, "secret": 40, "secretmix": 40, "secretshake": 20,
        "size": 12, "join": 12, "film": 12, "back": 6, "rule": 8, "editor": 12, "shelf": 12, "music": 10, "fill": 10, "tilt": 10, "call": 9, "turn": 9, "effect": 9, "rewrite": 8, "zoom": 8, "welcome": 8, "settings": 8,
        "privacy": 7, "selection": 7, "stage": 7, "combine": 7, "history": 7, "pointer": 7, "camera": 6, "bar": 6, "palette": 6, "pin": 4, "boxTail": 4, "gate": 4, "url": 9, "open": 5, "menu": 4, "intent": 4, "crop": 8, "agent": 6, "lens": 4,
        "movie": 3, "rescue": 3, "cue": 2, "pen": 12, "shape": 5, "group": 3, "permission": 3, "permit": 14, "seat": 8, "caption": 3, "align": 2, "snap": 2, "tail": 2,
    ]
    /// 오래 걸리는 것부터 그때 가장 짧은 묶음에 넣는다. 같은 목록이면 언제나 같게 나뉘어 빠지거나 겹치는 것이 없다.
    static func share(_ names: [String], _ n: Int, of m: Int) -> [String] {
        var bins = Array(repeating: (sum: 0.0, names: [String]()), count: m)
        for x in names.enumerated().sorted(by: { let a = costs[$0.element] ?? 1, b = costs[$1.element] ?? 1; return a == b ? $0.offset < $1.offset : a > b }) {
            let i = bins.indices.min { bins[$0].sum < bins[$1].sum }!
            bins[i].sum += costs[x.element] ?? 1; bins[i].names.append(x.element)
        }
        return bins[n - 1].names
    }

    static func run() async -> Bool {
        // 중간에 멈춰도 어디까지 했는지 남게 한다.
        setvbuf(stdout, nil, _IONBF, 0)
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
            if !ok { failures += 1 }
        }
        let args = CommandLine.arguments
        let place = args.last == "--self-test"
            ? FileManager.default.temporaryDirectory.appendingPathComponent("peeko-test-\(getpid())")
            : URL(fileURLWithPath: args.last!)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let dir = place.real
        Library.apart = dir.appendingPathComponent("home-\(getpid())", isDirectory: true); Trash.bin = dir.appendingPathComponent("trash-\(getpid())", isDirectory: true)
        // 어느 점검부터 돌려도 앱이 준비되어 있게 한다.
        await MainActor.run { NSApplication.shared.setActivationPolicy(.accessory); AppWindows.docked = false; Aside.begin(); MovieModel.defaults = nil; Sfx.defaults = .box("sfx"); Cue.silent = true; OpenedFiles.trial = []
            let own = "peeko-url-own-\(getpid())"; UrlBook.shared = UrlBook(UserDefaults.box(own)) }
        check("점검은 사용자의 보관함을 쓰지 않음", [Library.home, Vault.home, Library.folder, RawStore.folder, MusicStore.folder, Joined.folder].allSatisfy { $0.real.path.hasPrefix(dir.path) }, Library.folder.path)
        // 편집 정보도 사용자의 것과 섞이지 않게 점검 폴더에 둔다.
        Ties.folder = dir.appendingPathComponent("notes-\(getpid())", isDirectory: true); Draft.folder = dir.appendingPathComponent("drafts-\(getpid())", isDirectory: true)

        // 앱의 시계를 손으로 넘기고, '동작 줄이기'도 이 Mac의 설정과 상관없이 정한다. 켠 것은 PEEKO_STILL로 따로 돌린다.
        Tongue.forced = Bundle.main.preferredLocalizations
        await Moment.hold(); Motion.forced = ProcessInfo.processInfo.environment["PEEKO_STILL"] != nil
        // GitHub의 Mac처럼 화면을 그리는 줄이 가끔 멈추는 것을 흉내 낸다. 값은 가장 긴 멈춤(ms).
        if let most = ProcessInfo.processInfo.environment["PEEKO_JOLT"].flatMap({ Double($0) }) {
            let t = Timer(timeInterval: 0.23, repeats: true) { _ in Thread.sleep(forTimeInterval: Double.random(in: 0...most) / 1000) }
            RunLoop.main.add(t, forMode: .common)
        }
        func opening() async {
            // 좌표 변환: 보조 화면(음수 원점)의 왼쪽 위 영역
            let source = Capture.sourceRect(CGRect(x: -1900, y: 900, width: 100, height: 80),
                                            inScreenFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
            check("좌표 변환", source == CGRect(x: 20, y: 100, width: 100, height: 80), "\(source)")

            // 스크롤 합성: 고정 머리글/바닥글, 불규칙 이동, 멈춤, 되돌림, 건너뜀
            let page = pageImage(width: 600, height: 4000)
            let header = 60, footer = 40, viewport = 700
            func frame(_ y: Int) -> CGImage {
                let c = context(600, viewport)
                let body = viewport - header - footer
                c.draw(page.cropping(to: CGRect(x: 0, y: y, width: 600, height: body))!,
                       in: CGRect(x: 0, y: footer, width: 600, height: body))
                c.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.5, alpha: 1))
                c.fill(CGRect(x: 0, y: viewport - header, width: 600, height: header))
                c.setFillColor(CGColor(srgbRed: 0.5, green: 0.1, blue: 0.1, alpha: 1))
                c.fill(CGRect(x: 0, y: 0, width: 600, height: footer))
                return c.makeImage()!
            }
            let s = Stitcher(width: 600, height: viewport)
            var y = 0, outcomes: [Stitcher.Outcome] = [s.add(frame(0))]
            for d in [37, 120, 0, 251, 3, 400, 180] { y += d; outcomes.append(s.add(frame(y))) }
            let begun = Date()
            outcomes.append(s.add(frame(y - 90)))
            let cost = Date().timeIntervalSince(begun)
            check("스크롤 이동량", outcomes == [.first, .appended(37), .appended(120), .unchanged, .appended(251),
                                          .appended(3), .appended(400), .appended(180), .moved], "\(outcomes)")
            check("스크롤 건너뜀 거부", s.add(frame(y + 1500)) == .noMatch)
            let stitched = s.result()!
            check("스크롤 길이", stitched.height == viewport + y, "\(stitched.height)px, 프레임당 \(Int(cost * 1000))ms")
            let got = stitched.cropping(to: CGRect(x: 0, y: header, width: 600, height: viewport - header - footer + y))!
            let want = page.cropping(to: CGRect(x: 0, y: 0, width: 600, height: got.height))!
            check("스크롤 화소 일치", maxDifference(got, want) <= 2, "최대 차이 \(maxDifference(got, want))")
            try? Library.writePNG(stitched, to: dir.appendingPathComponent("stitched.png"), scale: 1)

            // OCR
            let c = context(900, 260)
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 260))
            for (i, t) in ["화면 캡처 테스트", "Hello Peeko 2026"].enumerated() {
                let m = Mark(tool: .text, start: CGPoint(x: 40, y: 160 - i * 100), end: .zero, color: CGColor(gray: 0, alpha: 1), width: 9, text: t)
                Renderer.paint(m, in: c)
            }
            let text = (try? await OCR.read(c.makeImage()!))?.text(breaks: true) ?? ""
            check("OCR", text.contains("화면 캡처") && text.contains("Peeko"), text.replacingOccurrences(of: "\n", with: " / "))

            // 주석 렌더링
            let r = Renderer(base)
            let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), yellow = CGColor(srgbRed: 1, green: 0.9, blue: 0, alpha: 1)
            var d = Drawing()
            d.marks = [
                Mark(tool: .spotlight, start: CGPoint(x: 60, y: 60), end: CGPoint(x: 940, y: 580), color: red, width: 6),
                Mark(tool: .pixelate, start: CGPoint(x: 80, y: 400), end: CGPoint(x: 420, y: 560), color: red, width: 6),
                Mark(tool: .highlight, start: CGPoint(x: 480, y: 420), end: CGPoint(x: 900, y: 460), color: yellow, width: 6),
                Mark(tool: .arrow, start: CGPoint(x: 200, y: 120), end: CGPoint(x: 460, y: 300), color: red, width: 8),
                Mark(tool: .rect, start: CGPoint(x: 480, y: 220), end: CGPoint(x: 700, y: 340), color: red, width: 6),
                Mark(tool: .ellipse, start: CGPoint(x: 730, y: 220), end: CGPoint(x: 900, y: 340), color: red, width: 6),
                Mark(tool: .text, start: CGPoint(x: 500, y: 120), end: .zero, color: red, width: 7, text: "여기를 보세요"),
                Mark(tool: .counter, start: CGPoint(x: 160, y: 200), end: .zero, color: red, width: 7, number: 1),
            ]
            let plain = r.export(d)!
            check("주석 크기 유지", plain.width == 1000 && plain.height == 640)
            let area = CGRect(x: 100, y: 100, width: 280, height: 120) // 모자이크 안쪽(위 원점)
            check("모자이크 적용", maxDifference(plain.cropping(to: area)!, base.cropping(to: area)!) > 40)
            d.backdrop = 0
            let framed = r.export(d)!
            check("배경 여백", framed.width == 1140 && framed.height == 780, "\(framed.width)×\(framed.height)")
            try? Library.writePNG(framed, to: dir.appendingPathComponent("annotated.png"), scale: 1)
            d.backdrop = nil; d.crop = CGRect(x: 100, y: 100, width: 300, height: 200)
            let cropped = r.export(d)!
            check("자르기", cropped.width == 300 && cropped.height == 200)

            // PNG 배율
            let png = dir.appendingPathComponent("scale.png")
            try? Library.writePNG(cropped, to: png, scale: 2)
            check("Retina 배율 보존", Library.loadImage(png)?.scale == 2)

            // 동영상: 2초 기록 + 1초 일시정지 + 1초 기록 + 1초 정지 화면 = 4초
            let gif = dir.appendingPathComponent("movie.gif")
            try? FileManager.default.removeItem(at: mov)
            do {
                let w = try MovieWriter(url: mov, width: 320, height: 240, fps: 30, tracks: [.system])
                func t(_ s: Double) -> CMTime { CMTime(seconds: 1000 + s, preferredTimescale: 48_000) }
                func feed(_ from: Double, _ to: Double) async throws {
                    for i in 0..<Int((to - from) * 30) {
                        let at = from + Double(i) / 30
                        try await w.add(pixelBuffer(320, 240, phase: at / 4), at: t(at))
                        w.appendAudio(tone(at: t(at), frames: 1600), track: .system)
                        try await Task.sleep(for: .milliseconds(8))
                    }
                }
                try await feed(0, 2)
                w.pause(at: t(2)); try await feed(2, 3); w.resume(at: t(3))
                try await feed(3, 4)
                try await w.finish(at: t(5))
                let asset = AVURLAsset(url: mov)
                let seconds = try await asset.load(.duration).seconds
                let audio = try await asset.loadTracks(withMediaType: .audio).count
                check("녹화 길이(일시정지 제외)", abs(seconds - 4) < 0.1, String(format: "%.2f초", seconds))
                check("녹화 소리 트랙", audio == 1)
                try await GIF.convert(mov, to: gif)
                let n = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
                check("GIF 프레임", (58...61).contains(n), "\(n)장")
            } catch { check("녹화/GIF", false, "\(error)") }

        }
        let base = pageImage(width: 1000, height: 640), mov = dir.appendingPathComponent("movie.mov")
        let suites: [(name: String, run: () async -> Void)] = [
            ("scroll", { ScrollTest.run(dir: dir, check: check); await ScrollTest.panel(dir: dir, check: check) }),
            ("movie", { await MovieTest.run(movie: mov, dir: dir, check: check) }),
            ("zoom", { await ZoomTest.run(dir: dir, check: check) }),
            ("reel", { await ReelTest.run(dir: dir, check: check) }),
            ("stretch", { await StretchTest.run(dir: dir, check: check) }),
            ("lanes", { await LaneShelfTest.run(dir: dir, check: check) }),
            ("deck", { await DeckTest.run(dir: dir, check: check) }),
            ("shuttle", { await ShuttleTest.run(dir: dir, check: check) }),
            ("swell", { await SwellTest.run(dir: dir, check: check) }),
            ("scale", { await ScaleTest.run(dir: dir, check: check) }),
            ("fill", { await FillTest.run(dir: dir, check: check) }),
            ("note", { await NoteTest.run(dir: dir, check: check) }),
            ("secret", { await SecretTest.run(dir: dir, check: check) }),
            ("secretshake", { await SecretTest.shaken(dir: dir, check: check) }),
            ("secretmix", { await SecretTest.mixes(dir: dir, check: check) }),
            ("signcut", { await SignTest.cuts(dir: dir, check: check) }),
            ("sign", { await SignTest.run(dir: dir, check: check) }),
            ("call", { await CallTest.run(dir: dir, check: check) }),
            ("voice", { await VoiceTest.run(dir: dir, check: check) }),
            ("caption", { await CaptionTest.run(dir: dir, check: check) }),
            ("music", { await MusicTest.run(dir: dir, check: check) }),
            ("effect", { await EffectTest.run(dir: dir, check: check) }),
            ("sheet", { await SheetTest.run(dir: dir, check: check) }),
            ("show", { await PointerShowTest.run(dir: dir, check: check) }),
            ("face", { await FaceTest.run(dir: dir, check: check) }),
            ("camera", { await CameraTest.run(dir: dir, check: check) }),
            ("keys", { RecordTest.captions(check: check) }),
            ("editor", { await EditorTest.run(base: base, dir: dir, check: check) }),
            ("group", { await GroupTest.run(base: base, dir: dir, check: check) }),
            ("tail", { await TailTest.run(base: base, dir: dir, check: check) }),
            ("boxTail", { await BoxTailTest.run(base: base, dir: dir, check: check) }),
            ("undo", { await UndoTest.run(base: base, check: check) }),
            ("appStrip", { await AppStripTest.run(check: check) }),
            ("popup", { await PopupTest.run(base: base, check: check) }),
            ("order", { await OrderTest.run(base: base, dir: dir, check: check) }),
            ("align", { await AlignTest.run(base: base, dir: dir, check: check) }),
            ("bar", { await BarTest.run(base: base, dir: dir, check: check) }),
            ("stage", { await StageTest.run(base: base, dir: dir, check: check) }),
            ("tone", { await ToneTest.run(dir: dir, check: check) }),
            ("tilt", { await TiltTest.run(dir: dir, check: check) }),
            ("glance", { await GlanceTest.run(dir: dir, check: check) }),
            ("combine", { await CombineTest.run(base: base, dir: dir, check: check) }),
            ("card", { await CardTest.run(image: base, dir: dir, check: check) }),
            ("selection", { await SelectionTest.run(image: base, dir: dir, check: check) }),
            ("window", { await WindowFilmTest.run(image: base, dir: dir, check: check) }),
            ("settings", { await SettingsTest.run(dir: dir, check: check); await RewriteTest.screens(dir: dir, check: check) }),
            ("lens", { await LensTest.run(dir: dir, check: check) }),
            ("rewrite", { await RewriteTest.run(dir: dir, check: check) }),
            ("snap", { await SnapTest.run(dir: dir, check: check) }),
            ("turn", { await TurnTest.run(dir: dir, check: check) }),
            ("clip", { await ClipTest.run(dir: dir, check: check) }),
            ("pointer", { await PointerTest.run(dir: dir, check: check) }),
            ("welcome", { await WelcomeTest.run(dir: dir, check: check) }),
            ("permission", { await PermissionTest.run(dir: dir, check: check) }),
            ("permit", { await PermitTest.run(dir: dir, check: check) }),
            ("palette", { await PaletteTest.run(dir: dir, check: check) }),
            ("text", { await TextTest.run(base: base, dir: dir, check: check) }),
            ("privacy", { await PrivacyTest.run(dir: dir, check: check) }),
            ("rescue", { await RescueTest.run(dir: dir, check: check) }),
            ("track", { await TrackTest.run(dir: dir, check: check) }),
            ("windowStyle", { await WindowStyleTest.run(dir: dir, check: check) }),
            ("clipboard", { await ClipboardTest.run(image: base, dir: dir, check: check) }),
            ("fileRule", { await FileRuleTest.run(image: base, check: check) }),
            ("agent", { await AgentTest.run(dir: dir, check: check) }),
            ("crop", { await CropEscTest.run(dir: dir, check: check) }),
            ("menu", { await MenuTest.run(dir: dir, check: check) }),
            ("open", { await OpenTest.run(dir: dir, check: check) }),
            ("clock", { await ClockTest.run(check: check) }),
            ("store", { await StoreTest.run(check: check) }),
            ("seat", { await SeatTest.run(dir: dir, check: check) }),
            ("intent", { await IntentTest.run(dir: dir, check: check) }),
            ("url", { await UrlGateTest.run(dir: dir, check: check) }),
            ("gate", { await AgentGateTest.run(dir: dir, check: check) }),
            ("ocr", { await OCRTest.run(dir: dir, check: check) }),
            ("pin", { await PinTest.run(image: base, dir: dir, check: check) }),
            ("history", { await HistoryTest.run(image: base, dir: dir, check: check) }),
            ("pack", { await PackTest.run(image: base, dir: dir, check: check) }),
            ("join", { await JoinTest.run(dir: dir, check: check) }),
            ("rule", { await RuleTest.run(dir: dir, check: check) }),
            ("back", { await BackTest.run(image: base, dir: dir, check: check) }),
            ("film", { await FilmTest.run(image: base, dir: dir, check: check) }),
            ("vault", { await VaultTest.run(image: base, dir: dir, check: check) }),
            ("ties", { await TiesTest.run(image: base, dir: dir, check: check) }),
            ("size", { await SizeTest.run(dir: dir, check: check) }),
            ("pace", { await PaceTest.run(dir: dir, check: check) }),
            ("words", { await WordsTest.run(check: check) }),
            ("tongue", { await TongueTest.run(dir: dir, check: check) }),
            ("trim", { await CropTest.run(dir: dir, check: check) }),
            ("textlook", { await TextLookTest.run(dir: dir, check: check) }),
            ("shape", { await ShapeTest.run(dir: dir, check: check) }),
            ("pen", { await PenTest.run(dir: dir, check: check) }),
            ("cue", { await CueTest.run(dir: dir, check: check) }),
            ("shelf", { await ShelfTest.run(image: base, dir: dir, check: check) }),
        ]
        // PEEKO_TEST=이름이면 그것만, 2/4면 넷으로 나눈 것 가운데 둘째만 돌린다. 비우면 모두 돌린다.
        let asked = ProcessInfo.processInfo.environment["PEEKO_TEST"] ?? "", share = asked.split(separator: "/").compactMap { Int($0) }
        var mine = suites.map(\.name)
        if share.count == 2, share[0] >= 1, share[0] <= share[1] { mine = Self.share(mine, share[0], of: share[1]) }
        else if !asked.isEmpty {
            guard mine.contains(asked) else { print("FAIL  모르는 점검: \(asked). 있는 것: \(mine.joined(separator: " "))"); return false }
            mine = [asked]
        }
        func timed(_ name: String, _ run: () async -> Void) async {
            let t = ContinuousClock.now; await run()
            print("TIME  \(name)  \((ContinuousClock.now - t) / .seconds(1))")
        }
        // 뒤의 몇 가지는 여기서 만든 그림과 영상을 쓴다.
        if mine.count > 1 || ["movie", "card", "shelf", "history"].contains(asked) { await timed("opening", opening) }
        for s in suites where mine.contains(s.name) { await timed(s.name, s.run) }

        print(failures == 0 ? "모두 통과" : "\(failures)개 실패")
        print("결과 폴더: \(dir.path)")
        return failures == 0
    }

    private static func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    /// 빈 줄이 섞인 문서처럼 보이는 결정적 이미지.
    static func pageImage(width: Int, height: Int) -> CGImage {
        let c = context(width, height)
        c.setFillColor(CGColor(gray: 0.98, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var seed: UInt64 = 42
        func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        var y = height - 30, line = 1
        while y > 0 {
            let words = (0..<(3 + rnd(5))).map { _ in String(UInt64(rnd(1 << 30)), radix: 36) }.joined(separator: " ")
            let m = Mark(tool: .text, start: CGPoint(x: 20, y: y), end: .zero, color: CGColor(gray: 0.1, alpha: 1), width: 2.6, text: "\(line). \(words)")
            Renderer.paint(m, in: c)
            y -= 24 + (rnd(6) == 0 ? 70 : 0); line += 1
        }
        return c.makeImage()!
    }

    private static func maxDifference(_ a: CGImage, _ b: CGImage) -> Int {
        guard a.width == b.width, a.height == b.height else { return 255 }
        func bytes(_ i: CGImage) -> [UInt8] {
            let c = context(i.width, i.height)
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            return Array(UnsafeRawBufferPointer(start: c.data!, count: c.bytesPerRow * c.height))
        }
        return zip(bytes(a), bytes(b)).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    private static func pixelBuffer(_ w: Int, _ h: Int, phase: Double) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.setFillColor(CGColor(gray: 0.9, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1))
        c.fillEllipse(in: CGRect(x: phase * Double(w - 60), y: 90, width: 60, height: 60))
        CVPixelBufferUnlockBaseAddress(pb!, [])
        return pb!
    }

    private static func tone(at time: CMTime, frames: Int) -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
        let step: Double = 2 * Double.pi * 440 / 48_000
        let samples: [Float] = (0..<(frames * 2)).map { (i: Int) -> Float in
            let angle = Double(i / 2) * step
            return Float(sin(angle) * 0.1)
        }
        let size = samples.count * 4
        var block: CMBlockBuffer?, out: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block!, offsetIntoDestination: 0, dataLength: size)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format.formatDescription,
            sampleCount: frames, presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &out)
        return out!
    }
}
