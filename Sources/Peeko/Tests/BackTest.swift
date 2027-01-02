@testable import PeekoCore
import AppKit

/// 앱이 스스로 다시 켜질 때 열려 있던 편집 창이 보던 그대로 돌아오는지 본다. 앱을 끄는 대신 창을 모두 닫고 다시 연다.
@MainActor
enum BackTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        // Dock에 내려 둔 창을 살피려면 일반 앱이어야 한다.
        AppWindows.docked = true; defer { AppWindows.docked = false }
        let fm = FileManager.default, work = dir.appendingPathComponent("back", isDirectory: true), home = work.appendingPathComponent("home", isDirectory: true)
        let was = (Vault.home, Ties.folder, RawStore.folder, Draft.folder), stores = (MovieModel.defaults, Editor.store)
        try? fm.removeItem(at: work); try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        Vault.home = home.real; Listen.silent = true; MovieModel.defaults = UserDefaults.box("back-model-\(getpid())"); Editor.store = UserDefaults.box("back-image-\(getpid())")
        Ties.folder = home.appendingPathComponent("notes", isDirectory: true); RawStore.folder = home.appendingPathComponent("originals", isDirectory: true); Draft.folder = home.appendingPathComponent("drafts", isDirectory: true)
        defer {
            quit(); Draft.leaving = false; Comeback.due = false; Comeback.drop()
            (Vault.home, Ties.folder, RawStore.folder, Draft.folder) = was; (MovieModel.defaults, Editor.store) = stores; Listen.silent = false; Vault.look()
        }
        do { try await go(image, work, check) } catch { check("다시 켜질 때 창 되돌리기", false, "\(error)") }
    }
    /// 열려 있는 편집기의 창. 제목으로 찾으면 Dock에 내려 둔 채 닫힌 옛 창을 집을 수 있다.
    private static func window(_ n: String) -> NSWindow? { AnnotateWindow.front.first { $0.title == n }?.window ?? MovieEditor.front.first { $0.title == n }?.window }
    private static func image(_ n: String) -> AnnotateWindow? { AnnotateWindow.front.first { $0.title == n } }
    /// 끄면 macOS가 창을 모두 닫는다.
    private static func quit() { for t in AnnotateWindow.front.map(\.title) + MovieEditor.front.map(\.title) { window(t)?.close() } }
    private static func restart(due: Bool, change: (inout [String: Any]) -> Void = { _ in }) async -> [String] {
        Comeback.due = due; Comeback.leave(); quit(); Draft.leaving = false; Comeback.due = false
        if let d = try? Data(contentsOf: Comeback.file), var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { change(&j); try? JSONSerialization.data(withJSONObject: j).write(to: Comeback.file) }
        return await Comeback.restore { _ in false }
    }
    /// 창이 언제 무엇 때문에 움직였는지. 다른 Mac에서만 실패할 때 까닭을 알 수 있게 적어 둔다.
    @MainActor private final class Trail {
        var note = ""; private var steps: [String] = [], seen: NSObjectProtocol?
        init(_ title: String) {
            seen = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: nil, queue: nil) { [weak self] n in
                MainActor.assumeIsolated {
                    guard let w = n.object as? NSWindow, w.title == title else { return }
                    let calls = Thread.callStackSymbols.compactMap { $0.split(separator: " ", maxSplits: 3).last.map(String.init) }
                    let from = calls.firstIndex { $0.contains("_setFrameCommon") }.map { calls[($0 + 1)...].prefix(4).map { String($0.prefix(48)) }.joined(separator: " < ") } ?? "?"
                    self?.steps.append("\(Int(w.frame.minX)),\(Int(w.frame.minY)) \(w.isVisible ? "뜸" : "안 뜸") \(from)")
                }
            }
        }
        func end() { if let seen { NotificationCenter.default.removeObserver(seen) }; seen = nil }
        var text: String { note + " / " + steps.joined(separator: " | ") }
    }
    private final class Dip: NSWindow { var rises = 0, fronts = 0; override func deminiaturize(_ s: Any?) { rises += 1 }; override func orderFrontRegardless() { fronts += 1; super.orderFrontRegardless() } }
    private static var order: [String] { (AnnotateWindow.front.map { ($0.depth, $0.title) } + MovieEditor.front.map { ($0.depth, $0.title) }).sorted { $0.0 < $1.0 }.map(\.1) }

    private static func go(_ picture: CGImage, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, raw = Vault.inside.appendingPathComponent("녹화.mov")
        try await ZoomTest.movie(raw); Ties.shot(raw)
        guard let m = await MovieModel.load(raw) else { check("원본 열기", false, ""); return }
        m.edit { m.notes = [Note(start: 1, end: 3)]; m.notes[0].text = "처음 글" }
        let film = try await m.export(); m.close()
        let plain = work.appendingPathComponent("그대로.png"), edited = work.appendingPathComponent("고침.png"), kept = work.appendingPathComponent("저장함.png")
        for u in [plain, edited, kept] { try Library.writePNG(picture, to: u, scale: 2) }
        func ready(_ u: URL) async -> MovieModel? { MovieEditor.open(u); await SelfTest.until(SelfTest.patient(8000)) { MovieEditor.open[u] != nil }; return MovieEditor.open[u]?.model }

        AnnotateWindow.open(plain); AnnotateWindow.open(edited); AnnotateWindow.open(kept)
        guard let r = await ready(raw), let f = await ready(film), let e = image("고침.png"), let k = image("저장함.png") else { check("창 열기", false, "\(order)"); return }
        e.desk.editor.drawing.stage.shadow = 0.77; k.desk.editor.drawing.stage.shadow = 0.33; _ = k.keep()
        r.quality = .small; r.pace = 15; r.seek(2.5); f.seek(4)
        f.edit { f.notes[0].text = "더 고친 글" }
        let area = WindowSeat.areas[0], names = [raw, film, plain, edited, kept].map(\.lastPathComponent)
        for (i, n) in names.enumerated() { window(n)?.setFrameOrigin(CGPoint(x: area.maxX - (window(n)?.frame.width ?? 0) - CGFloat(i * 9), y: area.minY + CGFloat(i * 13))) }
        // 앞뒤 차례를 섞는다. 영상이 이미지 사이에 있다.
        for n in [names[3], names[0], names[2], names[1], names[4]] { window(n)?.orderFrontRegardless() }
        await Moment.pass(200)
        let frames = names.map { window($0)?.frame }, before = order
        let lost = await restart(due: true); await Moment.pass(200)
        check("다시 켜지면 열려 있던 창이 모두 돌아옴", lost.isEmpty && Set(order) == Set(names) && order.count == 5, "\(order) \(lost)")
        check("자리와 크기가 그대로", names.map { window($0)?.frame } == frames, "\(frames) \(names.map { window($0)?.frame })")
        check("겹친 차례가 그대로", order == before, "\(before) \(order)")
        let r2 = MovieEditor.open[raw]?.model, f2 = MovieEditor.open[film]?.model
        check("영상은 보던 곳과 고른 화질로", abs((r2?.time ?? 0) - 2.5) < 0.05 && r2?.quality == .small && r2?.pace == 15 && abs((f2?.time ?? 0) - 4) < 0.05, "\(r2?.time ?? -1) \(f2?.time ?? -1)")
        check("완성본은 고치던 편집으로, 알림 없이", f2?.film == film && f2?.notes.first?.text == "더 고친 글" && f2?.noticed == false, "")
        func shadow(_ n: String) -> CGFloat? { image(n)?.desk.editor.drawing.stage.shadow }
        check("저장하지 않은 이미지도 그대로", shadow("고침.png") == 0.77 && shadow("저장함.png") == 0.33, "\(String(describing: shadow("고침.png"))) \(String(describing: shadow("저장함.png")))")
        let dirty = names.suffix(3).map { n in image(n).map { !$0.isSaved } }
        check("저장한 것은 닫을 때 묻지 않음", dirty == [false, true, false], "\(dirty)")
        check("같은 파일을 다시 열면 그 창", AnnotateWindow.holding(edited) === image("고침.png") && AnnotateWindow.holding(plain) != nil, "")
        check("적어 둔 것은 한 번만 씀", !fm.fileExists(atPath: Comeback.file.path), "")

        // 고친 완성본을 저장하고 창을 그대로 두었다. 고치던 것은 치워졌어도 보던 편집이 돌아와야 한다.
        if let f2 { _ = try await f2.export() }
        await MovieEditor.open[film]?.turn(flat: true); await MovieEditor.open[film]?.turn(flat: false)
        check("저장한 뒤 완성본으로 바꿨다 와도 보던 편집", MovieEditor.open[film]?.model.notes.first?.text == "더 고친 글", "")
        if let m = MovieEditor.open[film]?.model { _ = try await m.export() }
        _ = await restart(due: true)
        check("저장한 뒤 다시 켜져도 보던 편집", MovieEditor.open[film]?.model.notes.first?.text == "더 고친 글", "")

        await MovieEditor.open[film]?.turn(flat: true); _ = await restart(due: true)
        let flat = MovieEditor.open[film]?.model
        check("합쳐진 영상으로 보던 것은 그대로", flat?.film == nil && flat?.turn == .flat && flat?.noticed == false, "\(String(describing: flat?.turn))")
        // Dock에 내려 둔 것과 그사이 없어진 것.
        window(names[2])?.miniaturize(nil); window(names[4])?.close()
        await SelfTest.until(4000) { window(names[2])?.isMiniaturized == true }
        let small = window(names[2])?.isMiniaturized == true
        Comeback.due = true; Comeback.leave(); quit(); Draft.leaving = false; Comeback.due = false; try fm.removeItem(at: raw)
        let gone = await Comeback.restore { _ in false }; await SelfTest.until(4000) { window(names[2])?.isMiniaturized == true }
        check("없어진 파일은 알리고 나머지는 엶", gone == ["녹화.mov"] && Set(order) == Set([names[1], names[2], names[3]]), "\(gone) \(order)")
        // 스테이지 매니저를 켠 Mac에서는 창이 Dock으로 내려가지 않는다.
        if small { check("Dock에 내려 둔 창은 내려 둔 채로", window(names[2])?.isMiniaturized == true, "") } else { print("INFO  이 환경에서는 창이 Dock으로 내려가지 않음") }

        // 앞의 앱이 아직 끄는 중이면 다 적을 때까지 기다린다.
        Comeback.due = true; Comeback.leave(); quit(); Draft.leaving = false; Comeback.due = false; var looks = 0
        let waited = await Comeback.restore { _ in looks += 1; return looks < 6 }
        check("앞의 앱이 꺼질 때까지 기다림", (6..<20).contains(looks) && waited.isEmpty && order.count == 3 && shadow("고침.png") == 0.77, "\(looks) \(order)")
        // 맨 앞의 것이 없어져도 남은 것을 앞으로 부르고, 메뉴 막대도 그때 받는다.
        let away = work.appendingPathComponent("치움.png"); AnnotateWindow.open(plain)
        // Dock에 내려가 있었으면 올라오는 데 시간이 걸린다.
        await SelfTest.until(SelfTest.patient(4000)) { window(names[2])?.isMiniaturized == false && order.first == names[2] }
        check("내려 둔 창의 파일을 다시 열면 올라와 앞에 섬", window(names[2])?.isMiniaturized == false && order.first == names[2], "내렸음 \(small), 지금 \(window(names[2])?.isMiniaturized == true) \(order)")
        // 내려가는 중에는 macOS가 아직 내려간 창이 아니라고 답한다. 창이 Dock으로 내려가지 않는 환경에서도 보려고 알림을 흉내 낸다.
        let dip = Dip(contentRect: CGRect(x: -20000, y: -20000, width: 200, height: 120), styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false); dip.isReleasedWhenClosed = false
        func tell(_ n: Notification.Name) { NotificationCenter.default.post(name: n, object: dip) }
        AppWindows.present(dip, .behind); tell(NSWindow.willMiniaturizeNotification); tell(NSWindow.didMiniaturizeNotification); let calm = dip.rises
        tell(NSWindow.willMiniaturizeNotification); AppWindows.present(dip); let early = dip.rises; tell(NSWindow.didMiniaturizeNotification); let rose = dip.rises
        let low = dip.fronts; tell(NSWindow.didDeminiaturizeNotification); let high = dip.fronts; tell(NSWindow.didDeminiaturizeNotification)
        check("다 올라오면 한 번 더 앞으로", high == low + 1 && dip.fronts == high, "\(low) \(high) \(dip.fronts)")
        tell(NSWindow.willMiniaturizeNotification); tell(NSWindow.didMiniaturizeNotification)
        check("내려가는 중에 다시 부르면 다 내려간 뒤 올라옴", calm == 0 && early == 0 && rose == 1 && dip.rises == 1, "\(calm) \(early) \(rose) \(dip.rises)")
        dip.close(); AppWindows.closed(dip); AnnotateWindow.open(plain)
        let top = order.first
        let one = await { () -> [String] in
            Comeback.due = true; Comeback.leave(); quit(); Draft.leaving = false; Comeback.due = false; try? fm.moveItem(at: plain, to: away)
            if let d = try? Data(contentsOf: Comeback.file), var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { j["active"] = true; try? JSONSerialization.data(withJSONObject: j).write(to: Comeback.file) }
            return await Comeback.restore { _ in false }
        }()
        check("맨 앞의 파일이 없으면 다음 창을 앞으로", top == plain.lastPathComponent && one == [plain.lastPathComponent] && order.count == 2 && !AppWindows.unclaimed, "\(top ?? "") \(one) \(order) \(AppWindows.unclaimed)")
        try fm.moveItem(at: away, to: plain)
        let quiet = await restart(due: true) { $0["active"] = false }
        check("다른 앱을 쓰고 있었으면 앞으로 나오지 않음", quiet.isEmpty && order.count == 2 && AppWindows.unclaimed, "\(quiet) \(order)")
        // 편집을 남긴 것이 손상되었으면 파일이라도 열고 알린다.
        let hurt = await restart(due: true) { _ in
            for d in (try? fm.contentsOfDirectory(at: Draft.folder, includingPropertiesForKeys: nil)) ?? [] { try? Data("x".utf8).write(to: d.appendingPathComponent("drawing.plist")) }
        }
        check("편집을 되살리지 못하면 파일만 열고 알림", hurt == ["고침.png"] && order.contains("고침.png") && shadow("고침.png") != 0.77, "\(hurt) \(order)")
        // 한참 전에 적힌 것이면 사용자가 새로 켠 것이다.
        let late = await restart(due: true) { $0["at"] = Date(timeIntervalSinceNow: -3600).timeIntervalSinceReferenceDate }
        check("한참 전에 적힌 창은 열지 않음", late.isEmpty && !order.contains(names[1]) && !fm.fileExists(atPath: Comeback.file.path), "\(order)")
        quit(); Draft.flush()
        // 사용자가 끈 때는 저장하지 않은 이미지만 이어 간다.
        MovieEditor.open(film); await SelfTest.until(SelfTest.patient(8000)) { MovieEditor.open[film] != nil }
        window(names[3])?.close(); AnnotateWindow.open(edited); image("고침.png")?.desk.editor.drawing.stage.shadow = 0.5
        _ = await restart(due: false)
        check("직접 끈 뒤에는 저장하지 않은 이미지만", order == ["고침.png"] && shadow("고침.png") == 0.5, "\(order)")
        // 화면 밖으로 조금 나가게 둔 창도 그 자리다. 왼쪽은 스테이지 매니저가 새 창을 밀어내므로 오른쪽에서 본다. 놓은 자리도 macOS가 조금 고치므로, 놓인 그대로 돌아오는지를 본다.
        AnnotateWindow.open(plain); let out = CGPoint(x: area.maxX - 300, y: area.minY + 40); window(plain.lastPathComponent)?.setFrameOrigin(out); await Moment.pass(100)
        let set = window(plain.lastPathComponent)?.frame, trail = Trail(plain.lastPathComponent)
        _ = await restart(due: true) { j in trail.note = "\((j["cards"] as? [[String: Any]])?.map { "\($0["title"] ?? "") \($0["frame"] ?? "없음")" } ?? []) 앞 \(j["active"] ?? "")" }; trail.end()
        check("화면 밖으로 나가게 둔 창도 그 자리", (set?.maxX ?? 0) > area.maxX + 100 && window(plain.lastPathComponent)?.frame == set, "\(String(describing: set)) \(String(describing: window(plain.lastPathComponent)?.frame)) 화면 \(WindowSeat.areas) \(trail.text)")
        // 메뉴 막대를 넘겨받는 짧은 사이에 연 창이 앞의 창에 가려지면 안 된다.
        quit(); let lacks = AppWindows.lacks; var asked = 0; AppWindows.lacks = { asked += 1; return true }; defer { AppWindows.lacks = lacks }
        AnnotateWindow.open(plain); Moment.after(0.17) { AnnotateWindow.open(kept) }; await Moment.pass(500)
        check("메뉴 막대를 받는 사이에 연 창이 앞에 남음", asked == 1 && order.first == kept.lastPathComponent, "\(asked) \(order)")
        quit(); Draft.flush()
        check("닫으면 남기는 것이 없음", ((try? fm.contentsOfDirectory(atPath: Draft.folder.path)) ?? []).isEmpty, "\((try? fm.contentsOfDirectory(atPath: Draft.folder.path)) ?? [])")
    }
}
