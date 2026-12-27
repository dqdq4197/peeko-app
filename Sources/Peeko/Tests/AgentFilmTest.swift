@testable import PeekoCore
import AVFoundation
import AppKit

/// 에이전트가 동영상 편집기에서 자르고 빨리 감고 확대하고 글을 넣는 일. 꾸며 낸 가게 화면의 영상을 쓴다.
@MainActor
enum AgentFilmTest {
    private struct Said: Scribe { let words: [Heard]; func write(_ s: [Int16]) async throws -> [Heard] { words } }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("agent-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults; MovieModel.scribe = nil }
        reel(check)
        let url = dir.appendingPathComponent("agent-film.mov")
        do { try await DemoFilm.make(url); try await work(url, dir, check); try await sliced(url, dir, check); try await joined(dir, check); try await words(dir, check) } catch { check("에이전트의 영상 편집", false, "\(error)") }
    }
    private static func reel(_ check: (String, Bool, String) -> Void) {
        var r = Reel(duration: 10); let cut = r.cut(2, 4), once = r.clips.map { [$0.start, $0.end] }
        r.pace(5, 7, 2); let total = r.window.length
        check("구간을 자르고 빨리 감음", cut && once == [[0, 2], [4, 10]] && abs(total - 7) < 1e-6 && r.isCut(3), "\(once), \(total)")
        r.restore(3, 3.5); check("자른 곳을 되살림", !r.isCut(3) && abs(r.window.length - 9) < 1e-6, "\(r.clips)")
        var e = Reel(duration: 10); let head = e.cut(0, 3), tail = e.cut(8, 10); let ends = [e.clips[0].start, e.clips.last!.end]
        e.restore(1, 2); let all = e.cut(0, 10)
        check("앞뒤를 자르고 모두 자르지는 않음", head && tail && ends == [3, 8] && e.clips[0].start == 1 && !all && e.clips.count == 1, "\(ends) \(e.clips)")
        // 자르려는 곳 바로 앞의 짧은 조각은 남는다.
        var s = Reel(duration: 10); s.split(2); s.split(2.12); _ = s.cut(2.12, 4); check("이웃한 짧은 조각은 남김", !s.isCut(2.06) && s.isCut(3), "\(s.clips.map { [$0.start, $0.end] })")
    }
    private static func ids(_ r: AgentReply) -> [String] { r.body["added"] as? [String] ?? [] }

    private static func work(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("에이전트가 고칠 영상 열기", false, ""); return }
        defer { m.close() }
        let desk = FilmDesk(model: m)
        func save(_ r: AgentReply, _ n: String) { try? r.image?.write(to: dir.appendingPathComponent("agent-film-\(n).png")) }
        let seen = await desk.watch(nil, result: false); save(seen, "watch")
        let clicks = seen.body["clicks"] as? [[String: Any]] ?? []
        check("영상을 훑어보고 누른 곳을 알려 줌", !seen.failed && seen.image != nil && clicks.count == 4 && seen.body["seconds"] as? Double == 14, "\(seen.body["quiet"] ?? "") \(clicks.first ?? [:])")
        let one = await desk.watch([6], result: false); save(one, "one")
        let texts = one.body["text"] as? [[String: Any]] ?? [], out = texts.first { ($0["text"] as? String)?.contains("내보내기") == true }?["box"] as? [Int] ?? [], c = DemoFilm.clicks[3]
        let mid = out.count == 4 ? CGPoint(x: Double(out[0]) + Double(out[2]) / 2, y: Double(out[1]) + Double(out[3]) / 2) : .zero
        check("한 장면의 글자와 자리", abs(mid.x - c.x * desk.card.width) < 30 && abs(mid.y - c.y * desk.card.height) < 20, "\(out)")

        // 한 번에 여러 가지를 고친다.
        let n = m.done.count, r = await desk.edit([["do": "cut", "from": 0, "to": 1], ["do": "speed", "from": 12, "to": 14, "rate": 2], ["do": "zoom", "from": 4.5, "to": 7.5, "target": "326건"],
                                                  ["do": "note", "from": 9.5, "to": 12, "target": "내보내기", "text": "여기서 보고서를 보내요"], ["do": "note", "from": 1.2, "to": 3, "text": "매출을 눌러 엽니다"]])
        save(r, "edit")
        let z = m.zooms.first, tip = m.notes.first { $0.style == .call }?.tip
        check("한 번에 자르고 감고 확대하고 글을 넣음", !r.failed && m.zoomOn && m.zooms.count == 1 && m.notes.count == 2 && abs(m.trim.length - 12) < 0.02 && ids(r).count == 3, "\(r.body["error"] ?? "") \(m.trim.length)")
        check("글자로 가리킨 곳을 확대하고 가리킴", z.map { abs($0.stops[0].x - 0.51) < 0.09 && abs($0.stops[0].y - 0.3) < 0.06 } == true && tip.map { abs($0.x - c.x) < 0.03 && abs($0.y - c.y) < 0.04 } == true, "\(z?.stops ?? []) \(tip.map { [$0.x, $0.y] } ?? [])")
        check("실행 취소는 한 번", m.done.count == n + 1, "\(m.done.count - n)")
        let held = (m.reel, m.zooms, m.notes); m.undo(); let gone = m.reel.isWhole && m.zooms.isEmpty && m.notes.isEmpty; m.redo()
        check("한 번에 취소하고 되살림", gone && m.reel == held.0 && m.zooms == held.1 && m.notes == held.2, "")

        // 완성된 모습이 저장한 영상과 같다.
        let still = try await m.still(m.reel.joined(6)), file = dir.appendingPathComponent("agent-film-out.mov"); try await m.render(to: file)
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let real = try await g.image(at: CMTime(seconds: m.reel.joined(6) - m.trim.start, preferredTimescale: 600)).image
        let far = distance(still, real), raw = distance(try await desk.frame(6), real)
        check("보여 준 장면이 저장한 영상과 같음", far < 1 && raw > 10, "\(far), 원본과는 \(raw)")
        let from = Date(), done = await desk.watch([0.5, 6, 11], result: true), off = await desk.watch([0.5], result: true); save(done, "result")
        check("완성된 모습에는 잘라 낸 곳이 없음", !done.failed && done.image.flatMap { NSBitmapImageRep(data: $0) }.map { $0.pixelsHigh < 600 } == true && off.failed, String(format: "%.2f초", Date().timeIntervalSince(from)))

        // 잘못된 요청은 이유를 알리고 그대로 둔다.
        let before = (m.reel, m.zooms, m.notes, m.done.count)
        var bad: [AgentReply] = []
        for e: [[String: Any]] in [[["do": "cut", "from": 5, "to": 6], ["do": "zoom", "from": 5, "to": 7, "target": "326건"]], [["do": "cut", "from": 0, "to": 14]], [["do": "speed", "from": 1, "to": 3, "rate": 3]], [["do": "note", "from": 9, "to": 10, "text": "겹침"]],
                                   [["do": "zoom", "from": 8, "to": 9, "target": "없는 글자"]], [["do": "cut", "from": 5]], [["do": "remove", "id": "z0"]], [["do": "춤"]], [["do": "zoom", "from": 8, "to": 9, "at": [9999, 5]]]] { bad.append(await desk.edit(e)) }
        check("잘못된 영상 요청은 아무것도 바꾸지 않음", bad.allSatisfy(\.failed) && m.reel == before.0 && m.zooms == before.1 && m.notes == before.2 && m.done.count == before.3 && "\(bad[0].body["error"] ?? "")".contains("edits[1]"), bad.filter { !$0.failed }.map { "\($0.body)" }.joined())
        m.beginEdit(); let hands = await desk.edit([["do": "cut", "from": 5, "to": 6]]); m.endEdit(); check("사용자가 고치는 중이면 끼어들지 않음", hands.failed && m.reel == before.0, "\(hands.body["error"] ?? "")")
        // 글자를 찾는 사이에 사용자가 고치면 덮어쓰지 않는다.
        var met = 0; FilmDesk.onRead = { met += 1; m.edit { m.notes.removeAll { $0.style == .pill } } }; defer { FilmDesk.onRead = nil }
        let late = await desk.edit([["do": "zoom", "from": 8, "to": 9.2, "target": "312만"]]); FilmDesk.onRead = nil; check("그사이 사용자가 고쳤으면 그만둠", met == 1 && late.failed && m.zooms == before.1 && m.notes.count == 1, "\(late.body["error"] ?? "")"); m.undo()

        let away = await desk.edit([["do": "remove", "id": ids(r)[0]], ["do": "remove", "id": ids(r)[1]], ["do": "restore", "from": 0, "to": 1]])
        check("id로 지우고 자른 곳을 되살림", !away.failed && m.zooms.isEmpty && m.notes.count == 1 && m.reel.clips[0].start == 0, "\(away.body["error"] ?? "")")
        let auto = await desk.edit([["do": "zoom_clicks"]]); check("누른 곳마다 확대", !auto.failed && m.zooms.map(\.stops) == Zoom.auto(DemoFilm.clicks, duration: 14).map(\.stops), "\(m.zooms.count)")
        let none = await desk.edit([["do": "hurry_quiet"]]); check("멈춘 곳이 없으면 그렇다고 알림", none.failed && m.idle.isEmpty, "")

        // 화면이 6초 동안 그대로인 영상.
        let quiet = dir.appendingPathComponent("agent-quiet.mov"); try? FileManager.default.removeItem(at: quiet)
        let w = try MovieWriter(url: quiet, width: 960, height: 640, fps: 60, tracks: []), a = AgentTest.page(960, 640), b = AgentTest.page(1200, 800)
        for i in 0..<80 { let t = Double(i) / 10; try await w.add(try DemoFilm.buffer(t < 1 && i % 2 == 1 || t >= 7 && i % 2 == 0 ? b : a, 960, 640), at: CMTime(value: CMTimeValue(i), timescale: 10)) }
        try await w.finish(at: CMTime(seconds: 8, preferredTimescale: 600))
        guard let q = await MovieModel.load(quiet) else { check("멈춘 영상 열기", false, ""); return }
        defer { q.close() }
        let calm = FilmDesk(model: q), look = await calm.watch([2], result: false), spans = q.idle, h = await calm.edit([["do": "hurry_quiet"]])
        check("멈춘 곳을 찾아 빨리 감음", !look.failed && !h.failed && spans.count == 1 && spans[0].length > 4 && abs(8 - q.trim.length - MovieModel.saved(spans)) < 0.1, "\(spans) → \(q.trim.length)")
    }
    /// 화면을 자른 영상. 자리는 자르기 전의 화면에서 재고, 완성 장면에는 남긴 곳만 나온다.
    private static func sliced(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("에이전트가 고칠 자른 영상", false, ""); return }
        defer { m.close() }
        let desk = FilmDesk(model: m), all = DemoFilm.clicks, c = all[3]
        m.resetZooms(); m.edit { m.zooms = []; m.zoomOn = false; m.notes = [] }
        // 마지막에 누른 단추가 든 오른쪽만 남긴다.
        let left = (c.x * m.size.width - m.size.width * 0.3).rounded()
        m.edit { m.putCrop(CGRect(x: left, y: 0, width: m.size.width - left, height: m.size.height)) }
        let inside = all.filter(m.area.holds), seen = await desk.watch([11], result: false), box = seen.body["crop"] as? [Int] ?? []
        check("자른 곳을 알려 줌", box.count == 4 && abs(Double(box[0]) - m.area.minX * desk.card.width) < 1.5 && box[1] == 0 && inside.count < all.count && (seen.body["clicks"] as? [Any])?.count == inside.count, "\(box) \(inside.count)/\(all.count)")
        let out = await desk.edit([["do": "zoom", "from": 1, "to": 3, "at": [2, 2]]]), r = await desk.edit([["do": "note", "from": 9.5, "to": 12, "target": "내보내기", "text": "여기서 보내요"], ["do": "note", "from": 1, "to": 3, "text": "가운데", "at": [Int((m.area.midX * desk.card.width).rounded()), Int(desk.card.height / 2)]]])
        try? r.image?.write(to: dir.appendingPathComponent("agent-film-crop.png"))
        let tip = m.notes.first { $0.style == .call }?.tip, flat = m.notes.first { $0.style == .pill }
        check("자른 영상에서도 가리킨 곳에 놓고 잘린 곳은 알림", out.failed && !r.failed && tip.map { abs($0.x - c.x) < 0.03 && abs($0.y - c.y) < 0.04 } == true && flat.map { abs($0.x - 0.5) < 0.01 && abs($0.y - 0.5) < 0.01 } == true, "\(out.body["error"] ?? "") \(r.body["error"] ?? "") \(tip.map { [$0.x, $0.y] } ?? []) \(flat.map { [$0.x, $0.y] } ?? [])")
        let was = m.zooms, lost = await desk.edit([["do": "zoom", "from": 9, "to": 10, "target": "326건", "nth": 1]]), again = await desk.edit([["do": "zoom", "id": "z0", "from": 9, "to": 10, "target": "312만"]])
        check("잘린 글자와 쓸 수 없는 id를 알림", lost.failed && "\(lost.body)".contains("잘린") && again.failed && "\(again.body)".contains("remove") && m.zooms == was, "\(lost.body["error"] ?? "") / \(again.body["error"] ?? "")")
        let z = await desk.edit([["do": "zoom_clicks"]]), want = Zoom.auto(inside, duration: m.duration)
        check("남긴 곳에서 누른 것만 확대", want.isEmpty ? z.failed : !z.failed && m.zooms.map(\.stops) == want.map(\.stops), "\(m.zooms.count) \(z.body["error"] ?? "")")
        let still = try await m.still(m.reel.joined(11)), file = dir.appendingPathComponent("agent-film-crop.mov"); try await m.render(to: file)
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let real = try await g.image(at: CMTime(seconds: m.reel.joined(11) - m.trim.start, preferredTimescale: 600)).image, far = distance(still, real)
        check("자른 완성 장면이 저장한 영상과 같음", still.width == real.width && still.height == real.height && CGFloat(still.width) == m.frameSize.width && far < 1, "\(still.width)×\(still.height), \(m.frameSize), \(far)")
    }
    /// 가운데에 모양이 다른 영상을 끼운 것. 때는 이은 차례대로 재고, 읽는 장면과 고친 결과가 저장한 영상과 맞아야 한다.
    private static func joined(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let was = Joined.folder; Joined.folder = dir.appendingPathComponent("agent-joined", isDirectory: true); defer { Joined.folder = was }
        // 앞의 점검이 고쳐 둔 것이 따라오지 않게 새로 만든다.
        let url = dir.appendingPathComponent("agent-first.mov"); try await DemoFilm.make(url)
        let tall = dir.appendingPathComponent("agent-tall.mov"); try await JoinTest.movie(tall, 300, 600, [CGColor(srgbRed: 0.9, green: 0.7, blue: 0.15, alpha: 1), CGColor(srgbRed: 0.15, green: 0.3, blue: 0.85, alpha: 1)], hz: nil)
        guard let m = await MovieModel.load(url) else { check("에이전트가 고칠 이은 영상", false, ""); return }
        defer { m.close() }
        let desk = FilmDesk(model: m), c = DemoFilm.clicks[3]
        m.resetZooms(); m.edit { m.zooms = []; m.zoomOn = false; m.notes = [] }
        // 8초 자리에 2초짜리를 끼우면 11초의 장면은 13초가 된다.
        let plain = try await desk.frame(11)
        m.joining = "x"; let wait = await desk.edit([["do": "cut", "from": 1, "to": 2]]); m.joining = nil
        m.join([tall], at: .init(at: m.reel.joined(8), index: 1, inside: true)); await m.joinWork?.value; await Moment.pass(60)
        let seen = await desk.watch([8.5], result: false), parts = seen.body["joined"] as? [[String: Any]] ?? [], box = parts.count == 3 ? parts[1]["box"] as? [Int] ?? [] : []
        check("이어 붙이는 중에는 끼어들지 않음", wait.failed && "\(wait.body)".contains("이어 붙이는"), "\(wait.body["error"] ?? "")")
        check("이은 영상들의 이름과 때, 놓인 자리를 알려 줌", !seen.failed && parts.count == 3 && (parts[1]["from"] as? Double) == 8 && (parts[1]["to"] as? Double) == 10 && parts[1]["name"] as? String == "agent-tall" && box.count == 4 && box[0] > 0 && box[1] == 0 && box[3] == Int(desk.card.height) && parts[0]["box"] == nil && seen.body["seconds"] as? Double == 16, "\(parts)")
        let mid = try await desk.frame(8.5), late = try await desk.frame(9.5), next = try await desk.frame(13)
        func dot(_ i: CGImage, _ x: Double) -> [Int] { EditorTest.pixel(i, Int(Double(i.width) * x), i.height / 2).prefix(3).map { Int($0) } }
        check("이은 차례의 장면을 완성본의 자리대로 읽음", mid.width == plain.width && mid.height == plain.height && dot(mid, 0.5)[0] > 180 && dot(late, 0.5)[2] > 160 && dot(mid, 0.05).allSatisfy { $0 < 12 } && distance(plain, next) < 1, "\(mid.width)×\(mid.height) \(dot(mid, 0.5)) \(dot(late, 0.5)) \(dot(mid, 0.05)) \(distance(plain, next))")
        let r = await desk.edit([["do": "cut", "from": 0, "to": 1], ["do": "speed", "from": 8, "to": 10, "rate": 2], ["do": "note", "from": 11.5, "to": 14, "target": "내보내기", "text": "여기서 보내요"]])
        try? r.image?.write(to: dir.appendingPathComponent("agent-film-joined.png"))
        let tip = m.notes.first { $0.style == .call }?.tip
        check("이은 영상을 자르고 감고 글자를 가리킴", !r.failed && abs(m.trim.length - 14) < 0.02 && tip.map { abs($0.x - c.x) < 0.03 && abs($0.y - c.y) < 0.04 } == true, "\(r.body["error"] ?? "") \(m.trim.length) \(tip.map { [$0.x, $0.y] } ?? [])")
        let file = dir.appendingPathComponent("agent-film-joined.mov"); try await m.render(to: file)
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        var far: [Double] = []
        for t in [6.0, 9, 13] { let u = m.reel.joined(t); far.append(distance(try await m.still(u), try await g.image(at: CMTime(seconds: u - m.trim.start, preferredTimescale: 600)).image)) }
        check("이은 완성 장면이 저장한 영상과 같음", far.allSatisfy { $0 < 1.5 }, "\(far)")
        // 끼운 영상을 통째로 지웠다가 되살려도 두 영상의 경계는 그대로다.
        let edges = m.stock.edges, gone = await desk.edit([["do": "cut", "from": 8, "to": 10]]), cut = m.reel.isCut(9), back = await desk.edit([["do": "restore", "from": 8, "to": 10]])
        check("끼운 영상을 지우고 되살림", !gone.failed && cut && !back.failed && !m.reel.isCut(9) && m.stock.edges == edges && edges.allSatisfy { e in m.reel.clips.contains { abs($0.start - e) < 1e-6 } }, "\(gone.body["error"] ?? "") \(back.body["error"] ?? "") \(m.reel.clips.map { [$0.start, $0.end] })")
        // 글자를 읽는 사이에 사용자가 이은 영상을 채우기로 바꾸면 덮어쓰지 않는다.
        FilmDesk.onRead = { m.setFills(1, true) }; defer { FilmDesk.onRead = nil }
        let had = m.zooms, moved = await desk.edit([["do": "zoom", "from": 10, "to": 11.2, "target": "312만"]]); FilmDesk.onRead = nil
        check("그사이 이은 영상이 달라졌으면 그만둠", moved.failed && "\(moved.body)".contains("그사이") && m.zooms == had && m.stock.all[1].fills == true, "\(moved.body["error"] ?? "")")
    }
    /// 두 그림의 밝기 차이(0~255)의 평균.
    private static func distance(_ a: CGImage, _ b: CGImage) -> Double {
        func gray(_ i: CGImage) -> [UInt8] { var d = [UInt8](repeating: 0, count: 160 * 100); d.withUnsafeMutableBytes { let c = CGContext(data: $0.baseAddress, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!; c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: 160, height: 100)) }; return d }
        return zip(gray(a), gray(b)).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / 16000
    }
    /// 자막 만들고 고치기.
    private static func words(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("agent-music", isDirectory: true); Listen.silent = true
        defer { MusicStore.folder = real; Listen.silent = false }
        let url = try await MusicTest.film(dir, "agent-voice.mov")
        guard let m = await MovieModel.load(url) else { check("에이전트가 자막을 만들 영상", false, ""); return }
        defer { m.close() }
        let desk = FilmDesk(model: m); _ = await desk.watch([1], result: false)
        MovieModel.scribe = Said(words: ["주문을", "누르면", "바로", "끝나요"].enumerated().map { Heard(text: $1, start: 0.3 + Double($0) * 0.4, end: 0.3 + Double($0 + 1) * 0.4) })
        let made = await desk.subtitle(again: false), rows = made.body["captions"] as? [[String: Any]] ?? [], id = rows.first?["id"] as? String ?? "", again = await desk.subtitle(again: false)
        check("자막을 만들어 돌려줌", !made.failed && rows.count == 1 && (rows[0]["text"] as? String)?.contains("주문을") == true && again.failed, "\(made.body["error"] ?? rows)")
        let fix = await desk.edit([["do": "caption", "id": id, "text": "주문을 누르면 곧 끝나요"], ["do": "cut", "from": 0, "to": 1]])
        check("자막 한 줄을 고침", !fix.failed && m.shownCaptions.first?.text == "주문을 누르면 곧 끝나요" && abs(m.trim.start) >= 0 && m.reel.clips[0].start == 1, "\(fix.body["error"] ?? "") \(m.shownCaptions.map(\.text))")
        m.undo(); check("자막과 자르기를 함께 취소", m.shownCaptions.first?.text.contains("바로") == true && m.reel.isWhole, "")
    }
}
