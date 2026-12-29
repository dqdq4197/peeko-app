import AVFoundation
import AppKit
import SwiftUI
@testable import PeekoCore

/// 이어서 편집할 파일이 다른 Mac에서도 그대로 열리는지, 완성본에는 원본이 섞이지 않는지 본다.
@MainActor
enum PackTest {
    private static func on(_ mac: URL) {
        func at(_ n: String) -> URL { mac.appendingPathComponent(n, isDirectory: true) }
        Ties.folder = at("notes"); RawStore.folder = at("originals"); MusicStore.folder = at("music"); PictureStore.folder = at("backdrops"); PictureStore.forget()
        try? FileManager.default.createDirectory(at: at("media"), withIntermediateDirectories: true)
    }
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let was = (Ties.folder, RawStore.folder, MusicStore.folder, PictureStore.folder), defaults = MovieModel.defaults; MovieModel.defaults = nil; Listen.silent = true
        let work = dir.appendingPathComponent("pack", isDirectory: true); try? FileManager.default.removeItem(at: work)
        defer { (Ties.folder, RawStore.folder, MusicStore.folder, PictureStore.folder) = was; PictureStore.forget(); MovieModel.defaults = defaults; Listen.silent = false }
        do { try await film(image, work, check) } catch { check("이어서 편집할 동영상", false, "\(error)") }
        await choosing(image, dir, check)
    }

    private static func film(_ image: CGImage, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, mine = work.appendingPathComponent("보낸 Mac"), other = work.appendingPathComponent("받은 Mac")
        on(mine)
        let movie = mine.appendingPathComponent("media/여행 소개.mov"); try await ZoomTest.movie(movie)
        let raw = try RawStore.make(); try await PointerShowTest.gray(raw.screen); try RawStore.seal(raw, PointerShowTest.track(arrow: true), to: movie)
        let song = work.appendingPathComponent("song.wav"), photo = work.appendingPathComponent("photo.png")
        try MusicTest.tone(song, 440, 12) { _ in 0.2 }; try Library.writePNG(image, to: photo, scale: 1)
        let clicks = [ClickSpot(t: 1, x: 0.5, y: 0.5)]; MovieNote.setClicks(clicks, movie)
        guard let picture = PictureStore.add(photo) else { check("점검용 배경 사진", false, ""); return }
        var w = MovieNote.Work(); w.captions = [Caption(words: [.init("이어서 편집", 0.1, 0.5)])]
        w.tunes = [Tune(file: try MusicStore.add(song, keep: false), name: "노래")]
        var s = Stage(); s.backdrop = Stage.picked; s.picture = picture; w.stage = s
        MovieNote.setWork(w, movie)
        let sent = MovieNote.work(movie, duration: 5), pack = work.appendingPathComponent("여행 소개.peeko")
        var told: [Double] = []; try FilmPack.write(movie, to: pack) { told.append($0) }
        let size = (try fm.attributesOfItem(atPath: pack.path)[.size] as? Int64) ?? 0
        check("보여 준 크기대로 만들어짐", abs(size - FilmPack.size(movie)) < 4096 && told.last == 1 && told == told.sorted(), "\(size) / \(FilmPack.size(movie))")
        check("영상 파일과 이미지 파일을 가려냄", FilmPack.isFilm(pack) && !FilmPack.isFilm(movie), "")

        on(other)
        let media = other.appendingPathComponent("media"), got = try FilmPack.open(pack, into: media), back = MovieNote.work(got, duration: 5)
        check("다른 Mac에서도 편집이 그대로", sent != nil && back == sent && MovieNote.clicks(got) == clicks && back?.stage?.picture == picture && PictureStore.image(picture) != nil, "")
        check("동영상과 원본, 음악이 그대로", (try Data(contentsOf: got)) == (try Data(contentsOf: movie)) && got.lastPathComponent == "여행 소개.mov"
              && RawStore.find(got).map { fm.contentsEqual(atPath: $0.screen.path, andPath: raw.screen.path) } == true && fm.fileExists(atPath: MusicStore.url(w.tunes![0].file).path), got.lastPathComponent)
        if let m = await MovieModel.load(got) {
            check("받은 동영상을 편집기에서 엶", m.captions.first?.words.first?.text == "이어서 편집" && m.tunes.count == 1 && m.raw != nil && m.stage.picture == picture, "")
            m.close()
        } else { check("받은 동영상을 편집기에서 엶", false, "") }
        // 받은 것으로 만든 완성본은 앱을 다시 켜도 배경 사진을 지닌다.
        let ours = media.appendingPathComponent("받은 것의 완성본.mov"); try (Data(contentsOf: got) + Data([1, 2, 3])).write(to: ours)
        let noted = back.map { MovieNote.finish(ours, from: got, $0, quality: .small, pace: nil) }; PictureStore.forget()
        check("받은 것으로 만든 완성본의 배경 사진", noted == true && MovieNote.work(ours, film: true, duration: 5)?.stage?.picture == picture && FilmPack.parts(got, film: ours).contains { $0.name == "picture.jpg" }, "")
        if let t = Ties.find(ours) { try fm.removeItem(at: t.folder) }; try fm.removeItem(at: ours)
        w = back ?? w; w.captions = [Caption(words: [.init("받아서 고침", 0.1, 0.5)])]; MovieNote.setWork(w, got); MovieNote.flush()
        let again = try FilmPack.open(pack, into: media)
        check("같은 파일을 또 열면 고치던 데서 이어짐", again.real == got.real && MovieNote.work(again, duration: 5)?.captions?.first?.words.first?.text == "받아서 고침" && (try? fm.contentsOfDirectory(atPath: media.path).count) == 1, again.lastPathComponent)

        // 잘못된 파일은 아무것도 남기지 않고 거절한다.
        func left() -> [Int] { ["media", "notes", "originals", "incoming"].map { (try? fm.contentsOfDirectory(atPath: other.appendingPathComponent($0).path).count) ?? 0 } }
        let before = left(), whole = try Data(contentsOf: pack), bad = work.appendingPathComponent("bad.peeko")
        func refused(_ d: Data) throws -> Bool { try d.write(to: bad); do { _ = try FilmPack.open(bad, into: media); return false } catch { return true } }
        func made(_ name: String) throws -> Data {
            let j = try JSONEncoder().encode(FilmPack.Head(id: UUID(), title: "x", parts: [.init(name: "movie.mov", size: 1), .init(name: name, size: 1)]))
            return Data("peeko.film\n".utf8) + withUnsafeBytes(of: UInt64(j.count).bigEndian) { Data($0) } + j + Data([1, 2])
        }
        let cut = try refused(whole.dropLast(1000)), short = try refused(whole.prefix(15)), up = try refused(made("../../밖.mov")), odd = try refused(made("raw/../x")), twice = try refused(made("movie.mp4"))
        check("덜 받았거나 이상한 파일은 열지 않음", cut && short && up && odd && twice && left() == before, "\([cut, short, up, odd, twice]) \(before) \(left())")
        on(mine)
        let stop = Task.detached { try FilmPack.write(movie, to: work.appendingPathComponent("그만둠.peeko")) { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        let stopped = (try? await stop.value) == nil
        check("만들다 그만두면 남기지 않음", stopped && ((try? fm.contentsOfDirectory(atPath: work.path)) ?? ["그만둠"]).allSatisfy { !$0.contains("그만둠") && !$0.hasSuffix("peeko-part") }, "")

        guard let m = await MovieModel.load(movie) else { check("보낼 동영상을 엶", false, ""); return }
        var out: [URL] = []; m.sharer.perform = { out.append($1) }
        m.sharer.what = .work; var closed = 0; m.sharer.send(.airdrop) { closed += 1 }
        for _ in 0..<SelfTest.patient(400) where out.isEmpty { await Moment.pass(20) }
        check("편집기에서 이어서 편집할 파일을 보냄", closed == 1 && out.first?.lastPathComponent == "여행 소개.peeko" && out.first.map(FilmPack.isFilm) == true && m.progress == nil, "\(out)")
        for dark in [false, true] { for what in [Sharer.What.finished, .work] {
            m.sharer.what = what
            await shot(FilmSharePanel(model: m, sharer: m.sharer) {}, dark, work.deletingLastPathComponent().appendingPathComponent("share-film-\(what)-\(dark ? "dark" : "light").png"))
        } }
        m.close(); out.forEach { try? fm.removeItem(at: $0) }
    }

    private static func shot(_ v: some View, _ dark: Bool, _ url: URL) async {
        let h = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 288, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = h; w.setContentSize(h.fittingSize); h.layoutSubtreeIfNeeded(); await Moment.pass(250)
        w.setContentSize(h.fittingSize); h.layoutSubtreeIfNeeded(); await Moment.pass(50)
        EditorTest.snapshot(h, url); w.close(); await Moment.pass(200)
    }

    private static func choosing(_ image: CGImage, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let suite = "pack-test-\(getpid())", store = UserDefaults.box(suite); defer { store.removePersistentDomain(forName: suite) }
        let x = Exporter(defaults: store), s = Sharer(exporter: x), png = Project.png(image)!
        x.open(image, scale: 1, name: "가린 화면")
        s.editable = { Sharer.temp("가린 화면", Project.ext) { try Project(scale: 1, png: png, drawing: Drawing()).write(to: $0) } }
        var out: [URL] = []; s.perform = { out.append($1) }
        check("늘 완성본이 먼저 골라져 있음", s.what == .finished, "")
        s.send(.mail) {}; for _ in 0..<SelfTest.patient(200) where out.count < 1 { await Moment.pass(20) }
        s.what = .work; s.send(.mail) {}; for _ in 0..<SelfTest.patient(200) where out.count < 2 { await Moment.pass(20) }
        check("고른 대로 그림이나 편집 파일을 보냄", out.count == 2 && out[0].pathExtension == "png" && out[1].pathExtension == Project.ext && (try? Project.load(out[1])) != nil, "\(out.map(\.lastPathComponent))")
        for dark in [false, true] { await shot(SharePanel(exporter: x, sharer: s) {}, dark, dir.appendingPathComponent("share-work-\(dark ? "dark" : "light").png")); s.what = .work }
        out.forEach { try? FileManager.default.removeItem(at: $0) }
    }
}
