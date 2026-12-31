import AVFoundation
import AppKit

/// 동영상 편집기 하나를 에이전트가 다루는 방법. 때는 언제나 원본 녹화의 초로 재므로, 자르거나 빨리 감은 뒤에도 같은 장면은 같은 때다.
/// 이어 붙인 영상에서는 이은 차례대로 늘어놓은 원본 전체의 초다.
@MainActor
struct FilmDesk {
    let model: MovieModel
    typealias Problem = AgentDesk.Problem
    typealias Line = (box: CGRect, words: [(String, CGRect)])

    // MARK: 좌표. 원본 화면 한 장을 긴 변 1568로 줄인 그림의 화소다.

    var k: CGFloat { min(1, AgentDesk.side / max(model.size.width, model.size.height)) }
    var card: CGSize { CGSize(width: (model.size.width * k).rounded(), height: (model.size.height * k).rounded()) }
    private func seen(_ x: Double, _ y: Double) -> [Int] { [Int((x * card.width).rounded()), Int((y * card.height).rounded())] }
    private func near(_ t: Double) -> Double { (t * 100).rounded() / 100 }
    /// 0.15가 0.14999…로 적히지 않게 십진수로 넘긴다.
    private func num(_ t: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.2f", t)) }

    static func name(_ z: Zoom) -> String { "z" + z.id.uuidString.prefix(8).lowercased() }
    static func name(_ n: Note) -> String { "n" + n.id.uuidString.prefix(8).lowercased() }
    static func name(_ c: Caption.Shown) -> String { "c" + c.cap.uuidString.prefix(8).lowercased() + "-\(c.words[0].index)" }

    // MARK: 보기

    /// 편집한 내용 전부. 그림은 따로 붙인다.
    func describe() -> [String: Any] {
        let m = model, r = m.reel
        func span(_ a: Double, _ b: Double) -> [String: Any] { ["from": num(a), "to": num(b)] }
        func with(_ a: [String: Any], _ b: [String: Any]) -> [String: Any] { a.merging(b) { $1 } }
        var o: [String: Any] = [
            "seconds": num(m.duration), "result_seconds": num(m.trim.length), "size": [Int(card.width), Int(card.height)], "playhead": num(m.time),
            "kept": r.clips.filter { $0.isHold || $0.end - $0.start > 0.01 }.map { c in with(span(c.start, c.end), c.isHold ? ["hold": num(c.length)] : ["rate": c.rate]) },
            "clicks": m.clicks.filter(m.area.holds).prefix(200).map { ["t": num($0.t), "at": seen($0.x, $0.y)] as [String: Any] },
            "quiet": m.idle.map { span($0.start, $0.end) },
            "speech": m.speech.prefix(200).map { span($0.start, $0.end) },
            "zooms": m.activeZooms.map { z in with(span(z.start, z.end), ["id": Self.name(z), "scale": num(z.scale), "at": seen(z.stops[0].x, z.stops[0].y)]) },
            "notes": m.notes.map { n in
                with(span(n.start, n.end), ["id": Self.name(n), "style": n.style.rawValue, "text": n.text]).merging(n.tip.map { ["at": seen($0.x, $0.y)] } ?? [:]) { $1 }
            },
            "marks": m.signs.map { s in let r = s.rect; return with(span(s.start, s.end), ["kind": s.kind.rawValue, "box": s.kind == .arrow ? seen(s.ax, s.ay) + seen(s.bx, s.by) : seen(r.minX, r.minY) + seen(r.width, r.height)]) },
            "captions": m.shownCaptions.prefix(300).map { c in with(span(r.source(c.start), r.source(c.end, before: true)), ["id": Self.name(c), "text": c.text]) },
        ]
        // 화면을 잘랐으면 남긴 곳을 알린다. 자리는 자르기 전의 화면에서 그대로 잰다.
        if m.crop != nil { let a = m.area; o["crop"] = seen(a.minX, a.minY) + seen(a.width, a.height) }
        // 이어 붙였으면 어느 영상이 언제 나오는지와, 화면이 작아 남는 곳이 있으면 놓인 자리를 알린다.
        if !m.stock.isPlain {
            o["joined"] = m.stock.all.indices.map { i in
                let s = m.stock.all[i], r = m.stock.range(i), b = m.basis.seats[i].intersection(.unit)
                return with(span(r.lowerBound, r.upperBound), ["name": s.file == nil ? MovieModel.title(m.url) : s.name ?? L("동영상")]).merging(b == .unit ? [:] : ["box": seen(b.minX, b.minY) + seen(b.width, b.height)]) { $1 }
            }
        }
        o["selected"] = [m.pickedZoom.map(Self.name), m.pickedWords.map(Self.name), m.pickedLine.map(Self.name)].compactMap { $0 }
        if !m.looked || !m.listened { o["note"] = L("멈춘 곳과 말소리를 아직 찾는 중이라 quiet와 speech가 모자랄 수 있다") }
        return o
    }

    /// 원본의 장면 하나. 이어 붙인 영상은 완성본에서처럼 첫 영상의 화면에 맞춰 놓은 모습이다.
    func frame(_ t: Double, side: CGFloat = 0) async throws -> CGImage {
        let g = (model.stock.isPlain ? Cut(film: model.main.asset) : try laid()).pictures()
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        if side > 0 { g.maximumSize = CGSize(width: side, height: side) }
        return try await g.image(at: CMTime(seconds: min(max(0, t), max(0, model.duration - 0.05)), preferredTimescale: 6000)).image
    }
    private func laid() throws -> Cut {
        let r = try Reel.compose([model.basis.lanes[0]], [Clip(start: 0, end: model.duration)], size: model.size)
        return Cut(film: r.film, canvas: r.canvas)
    }
    private func lines(_ image: CGImage) async -> [Line] { AgentDesk.rows(await TextLines.find(in: image)) }

    /// times가 하나면 크게 보여 주고 글자도 읽는다. 여럿이면 나란히 붙인다. result면 편집된 모습이다.
    func watch(_ times: [Double]?, result: Bool) async -> AgentReply {
        for _ in 0..<400 where !(model.looked && model.listened) && !model.closed { try? await Moment.wait(0.02) }
        let d = model.duration, all = times ?? (0..<12).map { d * (Double($0) + 0.5) / 12 }
        guard !all.isEmpty, all.count <= 16, all.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= d + 0.05 }) else { return .fail(L("times는 0부터 \(num(d))까지의 초를 1개에서 16개까지 적는다")) }
        var body = describe()
        do {
            if result {
                let u = all.compactMap(shown)
                guard !u.isEmpty else { return .fail(L("그때는 모두 잘라 낸 곳이다")) }
                return AgentReply(body: body, image: try await sheet(u))
            }
            if all.count == 1 {
                let i = try await frame(all[0]), s = Double(card.width) / Double(i.width)
                body["text"] = await lines(i).prefix(200).map { l in
                    ["text": l.words.map(\.0).joined(separator: " "), "box": [l.box.minX * s, (CGFloat(i.height) - l.box.maxY) * s, l.box.width * s, l.box.height * s].map { Int($0.rounded()) }] as [String: Any]
                }
                return AgentReply(body: body, image: Self.board([(i, nil)], width: card.width))
            }
            var tiles: [(CGImage, String?)] = []
            for t in all { tiles.append((try await frame(t, side: 700), Self.clock(t))) }
            return AgentReply(body: body, image: Self.board(tiles, width: AgentDesk.side))
        } catch { return .fail(L("장면을 읽지 못했다: \(error.localizedDescription)")) }
    }
    /// 완성본에 나오는 때면 그 이은 때. 앞뒤로 잘라 낸 곳도 나오지 않는 곳이다.
    private func shown(_ t: Double) -> Double? {
        let r = model.reel, u = r.joined(t), w = model.trim
        return t >= 0 && t <= model.duration && !r.isCut(t) && u >= w.start - 1e-6 && u <= w.end + 1e-6 ? u : nil
    }
    /// 편집된 모습을 저장할 때와 같은 방법으로 만들어 붙인다. 때는 이은 때로 받고 원본의 때로 적는다.
    private func sheet(_ u: [Double]) async throws -> Data? {
        var tiles: [(CGImage, String?)] = []
        for u in u { tiles.append((try await model.still(u), Self.clock(model.reel.source(u)))) }
        return Self.board(tiles, width: AgentDesk.side)
    }
    static func clock(_ t: Double) -> String { let n = Int((t * 10).rounded()); return String(format: "%d:%02d.%d", n / 600, n / 10 % 60, n % 10) }
    /// 장면들을 줄 맞춰 붙이고 왼쪽 위에 때를 적는다.
    static func board(_ tiles: [(image: CGImage, label: String?)], width: CGFloat) -> Data? {
        guard let first = tiles.first?.image else { return nil }
        let n = tiles.count, tall = first.height > first.width, cols = n == 1 ? 1 : n <= 4 && !tall ? 2 : n <= 9 && !tall ? 3 : min(n, tall ? 6 : 4), gap: CGFloat = n == 1 ? 0 : 6
        let w = floor((width - gap * CGFloat(cols - 1)) / CGFloat(cols)), h = (w * CGFloat(first.height) / CGFloat(first.width)).rounded(), rows = (n + cols - 1) / cols
        let all = CGSize(width: w * CGFloat(cols) + gap * CGFloat(cols - 1), height: h * CGFloat(rows) + gap * CGFloat(rows - 1))
        guard let c = CGContext(data: nil, width: Int(all.width), height: Int(all.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.setFillColor(CGColor(gray: 0.12, alpha: 1)); c.fill(CGRect(origin: .zero, size: all))
        for (i, t) in tiles.enumerated() {
            let r = CGRect(x: CGFloat(i % cols) * (w + gap), y: all.height - CGFloat(i / cols) * (h + gap) - h, width: w, height: h)
            c.draw(t.image, in: r)
            guard let s = t.label else { continue }
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]))
            let b = CTLineGetTypographicBounds(l, nil, nil, nil), p = CGRect(x: r.minX + 6, y: r.maxY - 28, width: b + 14, height: 22)
            c.setFillColor(CGColor(gray: 0, alpha: 0.72)); c.addPath(CGPath(roundedRect: p, cornerWidth: 6, cornerHeight: 6, transform: nil)); c.fillPath()
            c.textPosition = CGPoint(x: p.minX + 7, y: p.minY + 6); CTLineDraw(l, c)
        }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    // MARK: 고치기

    /// 사용자가 하고 있는 일이 있으면 끼어들지 않는다.
    var busy: String? {
        let m = model
        if m.closed { return L("편집기 창이 닫혔다") }
        if m.progress != nil { return L("영상을 저장하는 중이다. 끝난 뒤에 다시 시도한다") }
        if m.scribing != nil { return L("자막을 만드는 중이다. 끝난 뒤에 다시 시도한다") }
        if m.joining != nil { return L("사용자가 영상을 이어 붙이는 중이다. 끝난 뒤에 다시 시도한다") }
        if m.take != nil { return L("사용자가 목소리를 녹음하는 중이다") }
        if m.before != nil || m.writing != nil || m.typedCaption != nil { return L("사용자가 지금 고치는 중이다. 잠시 뒤에 다시 시도한다") }
        return nil
    }
    /// 바꿀 것을 모두 만들어 본 뒤 한 번에 담는다. 실행 취소도 한 번이다.
    private struct Draft {
        var reel: Reel, zooms: [Zoom], on: Bool, notes: [Note], retext: [(Caption.Shown, String)] = [], shows: [Double] = [], made: [String] = []
    }
    private func number(_ o: [String: Any], _ key: String) throws -> Double {
        guard let n = (o[key] as? NSNumber)?.doubleValue, n.isFinite else { throw Problem(text: L("\(key)에 초를 적는다")) }
        return n
    }
    private func span(_ o: [String: Any], least: Double) throws -> (from: Double, to: Double) {
        let a = max(0, try number(o, "from")), b = min(model.duration, try number(o, "to"))
        guard b - a >= least - 1e-6 else { throw Problem(text: L("from부터 to까지가 \(num(least))초보다 짧거나 영상 밖이다. 영상은 \(num(model.duration))초다")) }
        return (a, b)
    }
    /// 가리키는 곳(0~1). 글자는 그 구간의 가운데, 처음, 끝 장면 차례로 찾는다.
    private func spot(_ o: [String: Any], _ a: Double, _ b: Double, _ memo: inout [Double: ([Line], CGSize)]) async throws -> CGPoint? {
        func pair(_ key: String, _ n: Int) throws -> [Double]? {
            guard let v = o[key] else { return nil }
            guard let p = (v as? [NSNumber])?.map(\.doubleValue), p.count == n, p.allSatisfy(\.isFinite) else { throw Problem(text: L("\(key)는 숫자 \(n)개다")) }
            return p
        }
        /// 화면을 자르고 남긴 곳인지.
        func kept(_ p: CGPoint) -> Bool { model.crop == nil || model.area.insetBy(dx: -1e-6, dy: -1e-6).contains(p) }
        func inside(_ x: Double, _ y: Double) throws -> CGPoint {
            guard x >= 0, y >= 0, x <= card.width, y <= card.height else { throw Problem(text: L("자리가 화면 밖이다. 화면은 \(Int(card.width))×\(Int(card.height))다")) }
            let p = CGPoint(x: x / card.width, y: y / card.height)
            guard kept(p) else { throw Problem(text: L("그곳은 화면 자르기로 잘려 완성본에 보이지 않는다. watch의 crop 안에서 고른다")) }
            return p
        }
        if let p = try pair("at", 2) { return try inside(p[0], p[1]) }
        if let p = try pair("box", 4) { return try inside(p[0] + p[2] / 2, p[1] + p[3] / 2) }
        guard let want = o["target"] as? String else { return nil }
        var last: Error = Problem(text: L("'\(want)'을 찾지 못했다"))
        for t in [(a + b) / 2, a + 0.05, b - 0.05].map({ ($0 * 20).rounded() / 20 }) {
            if memo[t] == nil { Self.onRead?(); let i = try await frame(t); memo[t] = (await lines(i), CGSize(width: i.width, height: i.height)) }
            let (l, s) = memo[t]!
            // 잘려 나간 글자는 찾지 않는다. 남은 곳에 하나뿐이면 nth 없이도 그것이다.
            let shown = l.filter { kept(CGPoint(x: $0.box.midX / s.width, y: 1 - $0.box.midY / s.height)) }
            do { let r = try AgentDesk.find(want, o["nth"] as? Int, in: shown); return CGPoint(x: r.midX / s.width, y: 1 - r.midY / s.height) } catch {
                // 화면에는 있지만 잘려 나간 글자면 그렇다고 알린다.
                last = shown.count < l.count && AgentDesk.has(want, in: l) && !AgentDesk.has(want, in: shown) ? Problem(text: L("'\(want)'은 화면 자르기로 잘린 곳에 있어 완성본에 보이지 않는다. watch의 crop 안에서 고른다")) : error
            }
        }
        throw last
    }

    private func apply(_ o: [String: Any], _ d: inout Draft, _ memo: inout [Double: ([Line], CGSize)]) async throws {
        // id를 받지 않는 일에 적으면 고친 줄 알고 하나를 더 넣게 되므로 조용히 넘기지 않는다.
        if let k = o["do"] as? String, o["id"] != nil, k != "caption", k != "remove" { throw Problem(text: L("\(k)에는 id를 쓰지 않는다. 이미 있는 것을 바꾸려면 remove로 지우고 새로 넣는다")) }
        switch o["do"] as? String {
        case "cut":
            let (a, b) = try span(o, least: Clip.shortest)
            guard d.reel.cut(a, b) else { throw Problem(text: L("그렇게 자르면 남는 장면이 없다")) }
            d.shows += [a - 0.2, b + 0.1]
        case "restore": let (a, b) = try span(o, least: Clip.shortest); d.reel.restore(a, b); d.shows.append((a + b) / 2)
        case "speed":
            let (a, b) = try span(o, least: Clip.shortest), r = try number(o, "rate")
            guard Clip.rates.contains(r) else { throw Problem(text: L("rate는 1, 1.5, 2, 4 가운데 하나다")) }
            d.reel.pace(a, b, r); d.shows.append((a + b) / 2)
        case "hurry_quiet":
            let c = d.reel.calm(model.calm)
            guard !c.isEmpty else { throw Problem(text: L("빨리 감을 만한 멈춘 곳이 없다")) }
            d.reel.hurry(c, MovieModel.hurryRate); d.shows += c.map { ($0.start + $0.end) / 2 }
        case "zoom":
            let (a, b) = try span(o, least: Zoom.shortest), s = (o["scale"] as? NSNumber)?.doubleValue ?? 2
            guard Zoom.scales.contains(s) else { throw Problem(text: L("scale은 \(num(Zoom.scales.lowerBound))부터 \(num(Zoom.scales.upperBound))까지다")) }
            if let z = d.zooms.first(where: { $0.start < b - 1e-6 && $0.end > a + 1e-6 }) { throw Problem(text: L("\(num(z.start))초부터 \(num(z.end))초까지 이미 확대한다(\(Self.name(z))). 지우거나 비켜 놓는다")) }
            guard let p = try await spot(o, a, b, &memo) else { throw Problem(text: L("확대할 곳을 target, box, at 가운데 하나로 정한다")) }
            let z = Zoom(start: a, end: b, scale: s, stops: [.init(t: a, x: p.x, y: p.y)])
            d.zooms = (d.zooms + [z]).sorted { $0.start < $1.start }; d.on = true; d.made.append(Self.name(z)); d.shows.append((a + b) / 2)
        case "zoom_clicks":
            guard !d.on || d.zooms.isEmpty else { throw Problem(text: L("이미 확대한 곳이 있다. 하나씩 zoom으로 넣거나 먼저 지운다")) }
            let all = Zoom.auto(model.clicks.filter(model.area.holds), duration: model.duration)
            guard !all.isEmpty else { throw Problem(text: model.clicks.isEmpty ? L("이 녹화에는 누른 곳의 기록이 없다") : L("남긴 화면 안에는 누른 곳이 없다")) }
            d.zooms = all; d.on = true; d.made += all.map(Self.name); d.shows += all.map { ($0.start + $0.end) / 2 }
        case "note":
            let (a, b) = try span(o, least: Note.shortest), text = (o["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let style = Note.Style(rawValue: o["style"] as? String ?? (o["target"] == nil && o["box"] == nil ? "pill" : "call")) else { throw Problem(text: L("style은 pill, call, title, sub 가운데 하나다")) }
            guard text.count <= Note.longest else { throw Problem(text: L("글은 \(Note.longest)자까지다")) }
            if let n = d.notes.first(where: { $0.start < b - 1e-6 && $0.end > a + 1e-6 }) { throw Problem(text: L("\(num(n.start))초부터 \(num(n.end))초까지 이미 글이 있다(\(Self.name(n))). 지우거나 비켜 놓는다")) }
            var n = Note(start: a, end: b, text: text, style: style); n.y = style.rest
            let p = try await spot(o, a, b, &memo)
            if style == .call {
                guard let p else { throw Problem(text: L("말풍선이 가리킬 곳을 target, box, at 가운데 하나로 정한다")) }
                var t = NoteTip(); t.x = p.x; t.y = p.y; n.tip = t; n.step = o["numbered"] as? Bool == true
            } else if let p {
                // 가리키지 않는 글은 자르고 남은 화면에서의 자리로 적는다.
                let a = model.area; n.x = (p.x - a.minX) / a.width; n.y = (p.y - a.minY) / a.height
            }
            guard !n.blank else { throw Problem(text: L("text가 비어 있다")) }
            d.notes = (d.notes + [n]).sorted { $0.start < $1.start }; d.made.append(Self.name(n)); d.shows.append((a + b) / 2)
        case "caption":
            guard let id = o["id"] as? String, let c = model.shownCaptions.first(where: { Self.name($0) == id }) else { throw Problem(text: L("그 id의 자막 줄이 없다. watch의 captions에서 고른다")) }
            guard !d.retext.contains(where: { $0.0.id == c.id }) else { throw Problem(text: L("같은 자막 줄을 두 번 고친다")) }
            guard let t = o["text"] as? String else { throw Problem(text: L("text가 없다. 줄을 지우려면 빈 글을 적는다")) }
            d.retext.append((c, t)); d.shows.append(model.reel.source((c.start + c.end) / 2))
        case "remove":
            guard let id = o["id"] as? String else { throw Problem(text: L("지울 것의 id가 없다")) }
            if let i = d.zooms.firstIndex(where: { Self.name($0) == id }) { d.shows.append((d.zooms[i].start + d.zooms[i].end) / 2); d.zooms.remove(at: i) }
            else if let i = d.notes.firstIndex(where: { Self.name($0) == id }) { d.shows.append((d.notes[i].start + d.notes[i].end) / 2); d.notes.remove(at: i) }
            else { throw Problem(text: L("id \(id)인 줌이나 글이 없다")) }
        default: throw Problem(text: L("do는 \(AgentTools.edits.joined(separator: ", ")) 가운데 하나다"))
        }
    }

    /// 장면의 글자를 읽기 시작할 때 부른다. 점검에서만 쓴다.
    static var onRead: (() -> Void)?
    func edit(_ items: [[String: Any]]) async -> AgentReply {
        guard !items.isEmpty, items.count <= 60 else { return .fail(L("edits는 1개에서 60개까지다")) }
        if let busy { return .fail(busy) }
        let m = model, was = (m.reel, m.zooms, m.zoomOn, m.notes, m.captions), cut = m.crop, stock = m.stock
        var d = Draft(reel: was.0, zooms: was.1, on: was.2, notes: was.3), memo: [Double: ([Line], CGSize)] = [:]
        for (n, o) in items.enumerated() {
            do { try await apply(o, &d, &memo) } catch { return .fail(L("edits[\(n)]: \((error as? Problem)?.text ?? error.localizedDescription). 아무것도 바꾸지 않았다")) }
        }
        // 글자를 읽는 동안 사용자가 고쳤으면 그 위에 덮어쓰지 않는다.
        if let busy { return .fail(busy) }
        guard m.reel == was.0, m.zooms == was.1, m.zoomOn == was.2, m.notes == was.3, m.captions == was.4, m.crop == cut, m.stock == stock else { return .fail(L("그사이 사용자가 영상을 고쳤다. watch로 다시 보고 시도한다")) }
        m.stopPlaying()
        m.edit {
            // 같은 자막의 뒤쪽 줄부터 바꿔야 앞줄의 낱말 번호가 밀리지 않는다.
            for (c, t) in d.retext.sorted(by: { $0.0.words[0].index > $1.0.words[0].index }) { m.retext(c, t) }
            if d.reel != m.reel { m.reel = d.reel }
            if d.on != m.zoomOn { m.zoomOn = d.on }
            if d.zooms != m.zooms { m.zooms = d.zooms }
            if d.notes != m.notes { m.notes = d.notes }
        }
        if m.pickedZoom == nil { m.picked = nil }; if m.pickedWords == nil { m.pickedNote = nil }; if m.pickedLine == nil { m.pickedCaption = nil }
        // 보고 있는 사람이 무엇이 바뀌었는지 알 수 있게 첫 자리로 옮긴다.
        var u: [Double] = []
        for j in d.shows.sorted().compactMap(shown) where j - (u.last ?? -1) > 0.05 { u.append(j) }
        if let f = u.first { m.seek(m.reel.source(f)) }
        var body = describe(); body["added"] = d.made
        if u.count > 9 { let all = u; u = (0..<9).map { all[$0 * (all.count - 1) / 8] } }
        do { return AgentReply(body: body, image: u.isEmpty ? nil : try await sheet(u)) } catch { body["note"] = L("바꿨지만 그림은 만들지 못했다: \(error.localizedDescription)"); return AgentReply(body: body) }
    }

    /// 말소리를 받아 적어 자막을 만든다. 끝날 때까지 기다린다.
    func subtitle(again: Bool) async -> AgentReply {
        if let busy { return .fail(busy) }
        let m = model
        guard m.captions.isEmpty || again else { return .fail(L("이미 자막이 있다. 손으로 고친 것까지 새로 만들려면 again을 true로 한다")) }
        guard !m.captionSources.isEmpty else { return .fail(L("받아 적을 소리가 없다")) }
        let was = m.captions
        m.makeCaptions()
        while m.scribing != nil, !m.closed { try? await Moment.wait(0.06) }
        guard !m.closed else { return .fail(L("편집기 창이 닫혔다")) }
        guard m.captions != was else { return .fail(L("자막을 만들지 못했다. 말소리를 찾지 못했거나 사용자가 멈췄다")) }
        return AgentReply(body: describe())
    }
}

extension Reel {
    /// a와 b에서 나누고, 그 사이에 든 조각을 고른다. 끝에 너무 가까워 나누지 못한 곳은 그 끝까지 함께 고른다.
    private mutating func pick(_ a: Double, _ b: Double) -> [Clip] {
        split(a); split(b)
        return clips.filter { let mid = ($0.start + $0.end) / 2; return mid > a && mid < b && $0.start >= a - Clip.shortest && $0.end <= b + Clip.shortest }
    }
    /// 그 사이를 지운다. 남는 것이 없으면 하지 않는다.
    mutating func cut(_ a: Double, _ b: Double) -> Bool {
        var r = self; let ids = Set(r.pick(a, b).map(\.id))
        guard !ids.isEmpty, r.clips.contains(where: { !ids.contains($0.id) && !$0.isHold && $0.end - $0.start > 0.05 }) else { return false }
        for id in ids { r.remove(id) }
        self = r; return true
    }
    mutating func pace(_ a: Double, _ b: Double, _ rate: Double) { for c in pick(a, b) { setRate(c.id, rate) } }
    /// 그 사이에 걸친 지운 곳을 되살린다.
    mutating func restore(_ a: Double, _ b: Double) {
        for i in clips.indices.dropLast().reversed() where clips[i].end < b && clips[i + 1].start > a { restore(after: i) }
        if a < clips[0].start { setStart(a) }
        if b > clips[clips.count - 1].end { setEnd(b) }
    }
}
