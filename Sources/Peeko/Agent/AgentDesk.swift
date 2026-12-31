import AppKit

/// 편집기 하나를 에이전트가 다루는 방법. 창이 없어도 되어 점검에서도 그대로 쓴다.
@MainActor
struct AgentDesk {
    let editor: Editor
    /// 에이전트에게 보내는 그림의 긴 변. 더 크면 줄여 보내고 좌표도 그 그림에 맞춘다.
    static let side: CGFloat = 1568

    // MARK: 좌표. 에이전트는 그림의 왼쪽 위에서 재고, 편집기는 이미지의 왼쪽 아래에서 잰다.

    var area: CGRect { editor.renderer.contentRect(editor.drawing) }
    var k: CGFloat { min(1, Self.side / max(area.width, area.height)) }
    func seen(_ r: CGRect) -> [Int] { [(r.minX - area.minX) * k, (area.maxY - r.maxY) * k, r.width * k, r.height * k].map { Int($0.rounded()) } }
    func point(_ v: [Double]) -> CGPoint { CGPoint(x: area.minX + v[0] / k, y: area.maxY - v[1] / k) }
    func rect(_ v: [Double]) -> CGRect { CGRect(x: area.minX + v[0] / k, y: area.maxY - (v[1] + v[3]) / k, width: v[2] / k, height: v[3] / k) }

    static func name(_ m: Mark) -> String { "m" + m.id.uuidString.prefix(8).lowercased() }

    // MARK: 보기

    /// 배경 없이 이미지와 표시만. 좌표를 잴 수 있게 언제나 area와 같은 크기다.
    func picture() -> Data? {
        var d = editor.drawing; d.stage = Stage()
        let out = editor.renderer.outputRect(d).integral, a = area.integral
        guard let whole = editor.renderer.export(d),
              let cut = whole.cropping(to: CGRect(x: a.minX - out.minX, y: out.maxY - a.maxY, width: a.width, height: a.height)) else { return nil }
        let w = Int((a.width * k).rounded()), h = Int((a.height * k).rounded())
        guard k < 1 else { return Self.png(cut) }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().flatMap(Self.png)
    }
    private static func png(_ i: CGImage) -> Data? { NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) }

    /// 원본에 있는 글자 줄. 가리거나 덮은 곳의 글은 빼서 에이전트에게 새어 나가지 않게 한다.
    func words() async -> [(box: CGRect, words: [(String, CGRect)])] {
        let d = editor.drawing.untoned, a = area.integral
        guard let image = editor.renderer.paperImage(d, a, Int(a.width), Int(a.height)) else { return [] }
        let found = await TextLines.find(in: image), hidden = editor.drawing.marks.filter { $0.tool == .pixelate || $0.patch != nil }.map { $0.patch?.rect ?? $0.rect }
        return Self.rows(found, a.origin, hidden)
    }
    /// 찾은 글자를 줄마다 묶어 위에서부터 늘어놓는다.
    static func rows(_ found: TextLines, _ o: CGPoint = .zero, _ hidden: [CGRect] = []) -> [(box: CGRect, words: [(String, CGRect)])] {
        zip(found.lines, found.texts).compactMap { boxes, texts in
            let w = zip(texts, boxes).map { ($0, $1.offsetBy(dx: o.x, dy: o.y)) }.filter { t, b in !t.isEmpty && !hidden.contains { $0.intersects(b) } }
            return w.isEmpty ? nil : (union(w.map(\.1)), w)
        }.sorted { abs($0.box.midY - $1.box.midY) > min($0.box.height, $1.box.height) / 2 ? $0.box.midY > $1.box.midY : $0.box.minX < $1.box.minX }
    }
    static func union(_ r: [CGRect]) -> CGRect { r.dropFirst().reduce(r[0]) { $0.union($1) } }

    func describe(_ m: Mark) -> [String: Any] {
        var o: [String: Any] = ["id": Self.name(m), "kind": Self.kind(m), "box": seen(m.bounds)]
        if !m.text.isEmpty { o["text"] = m.text }
        if m.tool == .counter { o["number"] = m.number }
        return o
    }
    static func kind(_ m: Mark) -> String {
        switch m.tool { case .rect: "box"; case .counter: "number"; case .pixelate: m.style == 2 ? "cover" : "blur"; default: m.tool.rawValue }
    }
    func look() async -> AgentReply {
        let lines = await words(), a = area
        return AgentReply(body: [
            "size": [Int((a.width * k).rounded()), Int((a.height * k).rounded())],
            "marks": editor.drawing.marks.map(describe),
            "selected": editor.pickedMarks.map(Self.name),
            "text": lines.prefix(200).map { ["text": $0.words.map(\.0).joined(separator: " "), "box": seen($0.box)] as [String: Any] },
        ], image: picture())
    }

    // MARK: 표시하기

    struct Problem: Error { let text: String }
    private static func plain(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
    /// 그 글자가 하나라도 있는지.
    static func has(_ target: String, in lines: [(box: CGRect, words: [(String, CGRect)])]) -> Bool { (try? find(target, 1, in: lines)) != nil }
    /// 글자가 있는 자리. 줄 전체가 같으면 그것을 먼저, 아니면 그 글자가 든 낱말들을 고른다.
    static func find(_ target: String, _ nth: Int?, in lines: [(box: CGRect, words: [(String, CGRect)])]) throws -> CGRect {
        let want = plain(target)
        guard !want.isEmpty else { throw Problem(text: L("target이 비어 있다")) }
        var hits = lines.filter { plain($0.words.map(\.0).joined()) == want }.map(\.box)
        if hits.isEmpty {
            for l in lines {
                let t = l.words.map { plain($0.0) }
                var i = 0
                while i < t.count {
                    // i에서 시작해 글자를 품는 가장 짧은 낱말 묶음. 첫 낱말을 빼도 품으면 다음에서 다시 본다.
                    if let j = (i..<t.count).first(where: { t[i...$0].joined().contains(want) }), !(i < j && t[(i + 1)...j].joined().contains(want)) { hits.append(union(l.words[i...j].map(\.1))); i = j + 1 } else { i += 1 }
                }
            }
        }
        if hits.isEmpty { throw Problem(text: L("'\(target)'을 그림에서 찾지 못했다. look이나 watch의 text에 있는 글자를 쓰거나 box로 자리를 준다")) }
        if let nth { guard hits.indices.contains(nth - 1) else { throw Problem(text: L("'\(target)'은 \(hits.count)곳에만 있다")) }; return hits[nth - 1] }
        if hits.count > 1 { throw Problem(text: L("'\(target)'이 \(hits.count)곳에 있다. nth로 위에서부터 몇 번째인지 정한다")) }
        return hits[0]
    }

    static func color(_ s: String?) throws -> CGColor? {
        guard let s else { return nil }
        let h = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard h.count == 6, let v = UInt32(h, radix: 16) else { throw Problem(text: L("color는 #RRGGBB로 적는다")) }
        return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    /// 그림을 작게 줄여 본 밝기. 단추의 테두리나 그래프처럼 글자가 아닌 것도 덜 가리는 데 쓴다.
    struct Grain {
        let area: CGRect, k: CGFloat, w: Int, h: Int, data: [UInt8]
        init?(_ image: CGImage?, _ area: CGRect) {
            guard let image else { return nil }
            let k = min(1, 1000 / max(area.width, area.height)), w = Int(area.width * k), h = Int(area.height * k)
            guard w > 0, h > 0 else { return nil }
            var d = [UInt8](repeating: 0, count: w * h)
            let ok = d.withUnsafeMutableBytes { b in
                guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
                c.interpolationQuality = .medium; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
            }
            guard ok else { return nil }
            self.area = area; self.k = k; self.w = w; self.h = h; data = d
        }
        /// 가장 흔한 밝기와 다른 화소의 비율. 고른 바탕이면 0이다.
        func busy(_ r: CGRect) -> CGFloat {
            let x0 = max(0, Int((r.minX - area.minX) * k)), x1 = min(w, Int((r.maxX - area.minX) * k)), y0 = max(0, Int((area.maxY - r.maxY) * k)), y1 = min(h, Int((area.maxY - r.minY) * k))
            guard x1 > x0, y1 > y0 else { return 0 }
            var n = [Int](repeating: 0, count: 32)
            for y in y0..<y1 { for x in x0..<x1 { n[Int(data[y * w + x]) >> 3] += 1 } }
            // 경계에 걸친 밝기가 둘로 갈리지 않게 이웃한 칸까지 같은 것으로 본다.
            var most = 0
            for i in 0..<32 {
                let low = i > 0 ? n[i - 1] : 0, high = i < 31 ? n[i + 1] : 0
                most = max(most, low + n[i] + high)
            }
            return 1 - CGFloat(most) / CGFloat((x1 - x0) * (y1 - y0))
        }
    }
    /// 표시를 놓을 때 피할 것들과 놓을 수 있는 곳.
    struct Ground {
        let area: CGRect, texts: [CGRect]; var marks: [CGRect] = [], grain: Grain?
        /// 이 자리에 놓으면 무엇을 얼마나 가리는지. 그림 밖으로 나가는 것은 가장 나쁘다.
        func cost(_ r: CGRect) -> CGFloat {
            func share(_ o: CGRect) -> CGFloat { let i = o.intersection(r); return i.isNull ? 0 : i.width * i.height / max(1, min(r.width * r.height, o.width * o.height)) }
            let i = area.intersection(r), out = 1 - (i.isNull ? 0 : i.width * i.height) / max(1, r.width * r.height)
            // 계산에서 생기는 아주 작은 차이로 순서가 바뀌지 않게 다듬는다. 같으면 앞에 적은 자리를 쓴다.
            var sum = out * 40
            for t in texts { sum += share(t) * 4 }
            for m in marks { sum += share(m) * 6 }
            if let grain { sum += grain.busy(r) * 3 }
            return (sum * 100).rounded() / 100
        }
        /// 선이 지나며 가리는 것.
        func cost(_ a: CGPoint, _ b: CGPoint, but own: CGRect) -> CGFloat {
            (0...16).reduce(0) { sum, i in
                let t = CGFloat(i) / 16, p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                if !area.contains(p) { return sum + 3 }
                return sum + (texts.contains { !$0.intersects(own) && $0.insetBy(dx: -2, dy: -2).contains(p) } ? 0.5 : 0) + (marks.contains { $0.contains(p) } ? 0.6 : 0)
            }
        }
    }
    private static let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), yellow = CGColor(srgbRed: 1, green: 0.84, blue: 0.1, alpha: 1)

    /// 요청 하나를 새 표시로 만든다. 화살표에 설명을 붙이면 둘이 된다.
    private func make(_ o: [String: Any], _ kind: String, _ lines: [(box: CGRect, words: [(String, CGRect)])], _ ground: Ground, _ next: inout Int) throws -> [Mark] {
        let s = editor.scale, tint = try Self.color(o["color"] as? String) ?? (kind == "highlight" ? Self.yellow : Self.red)
        let text = (o["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let at = try numbers(o, "at", 2).map(point), from = try numbers(o, "from", 2).map(point)
        var spot: CGRect?
        if let t = o["target"] as? String { spot = try Self.find(t, o["nth"] as? Int, in: lines) } else if let b = try numbers(o, "box", 4) { spot = rect(b) }
        if let b = spot, b.width < 1 || b.height < 1 || !b.intersects(area) { throw Problem(text: L("box가 그림 밖에 있다")) }
        func need() throws -> CGRect { guard let spot else { throw Problem(text: L("\(kind)에는 target이나 box가 있어야 한다")) }; return spot }
        func shape(_ tool: Tool, _ r: CGRect, _ style: Int = 0, _ width: CGFloat = 4) -> Mark {
            var m = Mark(tool: tool, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: tint, width: width * s); m.style = style; return m
        }
        /// 글 상자를 가운데가 p에 오게.
        func label(_ t: String, _ p: CGPoint) -> Mark {
            var m = Mark(tool: .text, start: .zero, end: .zero, color: tint, width: 3 * s); m.text = t; m.style = 2; m.rim = true
            if m.textBox.width > area.width * 0.45 { m.wrap = area.width * 0.42 }
            m.offset(p.x - m.textBox.midX, p.y - m.textBox.midY); return m
        }
        let ways = [(-1, 1), (1, 1), (-1, -1), (1, -1), (-1, 0), (1, 0), (0, 1), (0, -1)].map { x, y in let l = hypot(Double(x), Double(y)); return CGPoint(x: Double(x) / l, y: Double(y) / l) }
        switch kind {
        case "box", "ellipse":
            let r = try need(), pad = max(5 * s, r.height * 0.22)
            return [shape(kind == "box" ? .rect : .ellipse, r.insetBy(dx: kind == "box" ? -pad : -pad - r.width * 0.12, dy: -pad))]
        case "highlight": let r = try need(); return [shape(.highlight, r.insetBy(dx: -r.height * 0.12, dy: -r.height * 0.12))]
        case "blur", "cover": let r = try need(), p = max(2, r.height * 0.14); return [shape(.pixelate, r.insetBy(dx: -p, dy: -p), kind == "cover" ? 2 : 0, 1)]
        case "spotlight": let r = try need(), p = max(8 * s, r.height * 0.35); return [shape(.spotlight, r.insetBy(dx: -p, dy: -p))]
        case "arrow":
            let r = try need().insetBy(dx: -6 * s, dy: -6 * s), reach = min(max(64 * s, min(area.width, area.height) * 0.12), 150 * s)
            /// 상자 가장자리에서 p쪽으로 나온 점.
            func edge(_ u: CGPoint) -> CGPoint {
                let t = min(u.x == 0 ? .infinity : r.width / 2 / abs(u.x), u.y == 0 ? .infinity : r.height / 2 / abs(u.y))
                return CGPoint(x: r.midX + u.x * t, y: r.midY + u.y * t)
            }
            func built(_ tail: CGPoint, _ tip: CGPoint) -> [Mark] {
                var m = Mark(tool: .arrow, start: tail, end: tip, color: tint, width: 4 * s); m.shadow = true
                guard !text.isEmpty else { return [m] }
                let l = hypot(tail.x - tip.x, tail.y - tip.y), u = CGPoint(x: (tail.x - tip.x) / max(1, l), y: (tail.y - tip.y) / max(1, l))
                let b = label(text, .zero).textBox, out = min(u.x == 0 ? .infinity : b.width / 2 / abs(u.x), u.y == 0 ? .infinity : b.height / 2 / abs(u.y)) + 4 * s
                return [m, label(text, CGPoint(x: tail.x + u.x * out, y: tail.y + u.y * out))]
            }
            if let from {
                let l = hypot(from.x - r.midX, from.y - r.midY)
                guard l > 1, !r.contains(from) else { throw Problem(text: L("from이 가리키는 곳 안에 있다")) }
                return built(from, edge(CGPoint(x: (from.x - r.midX) / l, y: (from.y - r.midY) / l)))
            }
            // 가리는 것이 가장 적은 쪽에서 들어온다.
            return ways.map { u in let tip = edge(u); return built(CGPoint(x: tip.x + u.x * reach, y: tip.y + u.y * reach), tip) }
                .min { a, b in func c(_ m: [Mark]) -> CGFloat { ground.cost(m[0].start, m[0].end, but: r) + m.dropFirst().reduce(0) { $0 + ground.cost($1.bounds) } }; return c(a) < c(b) }!
        case "number":
            var m = Mark(tool: .counter, start: .zero, end: .zero, color: tint, width: 3.5 * s); m.rim = true
            m.number = min(9999, max(0, o["number"] as? Int ?? next)); next = m.number + 1
            if let at { m.start = at; m.end = at; return [m] }
            let r = try need(), d = m.counterRadius + 5 * s
            let spots = [CGPoint(x: r.minX - d, y: r.midY), CGPoint(x: r.maxX + d, y: r.midY), CGPoint(x: r.minX - d * 0.4, y: r.maxY + d * 0.7), CGPoint(x: r.midX, y: r.maxY + d), CGPoint(x: r.midX, y: r.minY - d)]
            return [spots.map { p in var c = m; c.start = p; c.end = p; return c }.min { ground.cost($0.bounds) < ground.cost($1.bounds) }!]
        case "text":
            guard !text.isEmpty else { throw Problem(text: L("text가 비어 있다")) }
            if let at, spot == nil { return [label(text, at)] }
            let r = try need().insetBy(dx: -4 * s, dy: -4 * s), b = label(text, .zero).textBox, gap = 26 * s
            /// 가리키는 곳에서 가장 가까운 가장자리로 꼬리를 뻗는다.
            func bubble(_ p: CGPoint) -> Mark {
                var m = label(text, p); let c = CGPoint(x: m.textBox.midX, y: m.textBox.midY)
                m.point(to: CGPoint(x: min(r.maxX, max(r.minX, c.x)), y: min(r.maxY, max(r.minY, c.y)))); return m
            }
            if let at { return [bubble(at)] }
            let up = r.height / 2 + b.height / 2 + gap
            var spots = [(0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (-1, 1), (1, -1), (-1, -1)].map { x, y in
                CGPoint(x: r.midX + CGFloat(x) * (y == 0 ? r.width / 2 + b.width / 2 + gap : b.width * 0.42), y: r.midY + CGFloat(y) * up)
            }
            // 위아래에 글이 붙어 있으면 옆으로 비켜난 곳에서 비스듬히 가리킨다.
            for x in [r.maxX + b.width / 2 + gap / 2, r.minX - b.width / 2 - gap / 2] { spots += [CGPoint(x: x, y: r.midY + up), CGPoint(x: x, y: r.midY - up)] }
            /// 몸통이 덮는 것과 꼬리가 지나는 것. 꼬리는 몸통 쪽이 넓으므로 양쪽 가장자리도 본다.
            let own = try need()
            func cost(_ m: Mark) -> CGFloat {
                let b = m.textBox, wide = min(b.width, b.height) * 0.3, root = CGPoint(x: min(b.maxX, max(b.minX, m.tip.x)), y: min(b.maxY, max(b.minY, m.tip.y)))
                let side = abs(root.y - m.tip.y) >= abs(root.x - m.tip.x)
                return ground.cost(b) + [-wide, 0, wide].map { ground.cost(CGPoint(x: root.x + (side ? $0 : 0), y: root.y + (side ? 0 : $0)), m.tip, but: own) }.max()!
            }
            return [spots.map(bubble).min { cost($0) < cost($1) }!]
        default: throw Problem(text: L("kind는 \(AgentTools.kinds.joined(separator: ", ")) 가운데 하나다"))
        }
    }
    private func numbers(_ o: [String: Any], _ key: String, _ n: Int) throws -> [Double]? {
        guard let v = o[key] else { return nil }
        guard let a = (v as? [NSNumber])?.map(\.doubleValue), a.count == n, a.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { throw Problem(text: L("\(key)는 숫자 \(n)개다")) }
        return a
    }

    /// 표시를 넣고 고치고 지운다. 모두 만들어 본 뒤에 시작하므로 하나라도 잘못되면 아무것도 바뀌지 않는다.
    /// 새 표시는 하나씩 놓아, 보고 있는 사람이 무엇이 생기는지 따라갈 수 있게 한다.
    func annotate(_ items: [[String: Any]], pace: Double = 0.14) async -> AgentReply {
        guard !items.isEmpty, items.count <= 40 else { return .fail(L("marks는 1개에서 40개까지다")) }
        editor.settleCrop()
        let lines = await words(), before = editor.drawing
        var marks = before.marks, fresh: [Mark] = [], touched: [String] = [], next = editor.nextNumber
        var ground = Ground(area: area, texts: lines.map(\.box), marks: marks.filter { ![.spotlight, .pixelate, .image, .highlight].contains($0.tool) }.map(\.bounds))
        ground.grain = Grain(editor.renderer.paperImage(before, area, Int(area.width), Int(area.height)), area)
        for (n, o) in items.enumerated() {
            do {
                if let id = o["id"] as? String {
                    guard let i = marks.firstIndex(where: { Self.name($0) == id }) else { throw Problem(text: L("id \(id)인 표시가 없다")) }
                    if o["remove"] as? Bool == true { marks.remove(at: i); continue }
                    try change(&marks[i], o, lines); touched.append(id); continue
                }
                guard let kind = o["kind"] as? String else { throw Problem(text: L("kind가 없다")) }
                let made = try make(o, kind, lines, ground, &next)
                fresh += made; if !["spotlight", "blur", "cover", "highlight"].contains(kind) { ground.marks += made.map(\.bounds) }
            } catch { return .fail(L("marks[\(n)]: \((error as? Problem)?.text ?? "\(error)"). 아무것도 바꾸지 않았다")) }
        }
        // 글자를 읽는 동안 사용자가 고쳤으면 그 위에 덮어쓰지 않는다.
        guard editor.drawing == before else { return .fail(L("그사이 사용자가 그림을 고쳤다. look으로 다시 보고 시도한다")) }
        editor.checkpoint()
        if marks != before.marks { editor.drawing.marks = marks }
        var put: [UUID] = [], stopped = false
        for m in fresh {
            // 넣는 도중에 취소하거나 지웠으면 거기서 그만둔다.
            if let last = put.last, !editor.drawing.marks.contains(where: { $0.id == last }) { stopped = true; break }
            editor.drawing.marks.append(m); put.append(m.id)
            if pace > 0, m.id != fresh.last?.id { try? await Moment.wait(pace) }
        }
        editor.chosenNumber = nil
        editor.dropCheckpointIfUnchanged()
        var body: [String: Any] = ["added": editor.drawing.marks.filter { put.contains($0.id) }.map(describe), "changed": touched]
        if stopped { body["note"] = L("넣는 도중 사용자가 취소해 멈췄다") }
        return AgentReply(body: body, image: picture())
    }
    private func change(_ m: inout Mark, _ o: [String: Any], _ lines: [(box: CGRect, words: [(String, CGRect)])]) throws {
        if let c = try Self.color(o["color"] as? String) { m.color = c }
        if let t = o["text"] as? String {
            guard m.tool == .text, !t.isEmpty else { throw Problem(text: L("글이 있는 표시만 text를 바꿀 수 있다")) }
            let was = m.textBox; m.text = t; let tip = m.hasTail ? m.tip : nil
            m.offset(was.midX - m.textBox.midX, was.midY - m.textBox.midY); if let tip { m.point(to: tip) }
        }
        if let n = o["number"] as? Int { guard m.tool == .counter else { throw Problem(text: L("번호 표시가 아니다")) }; m.number = min(9999, max(0, n)) }
        if let p = try numbers(o, "at", 2).map(point) {
            // 말풍선은 가리키던 곳을 그대로 가리킨다.
            let b = m.tool == .text || m.tool == .counter ? m.body : m.bounds, tip = m.hasTail ? m.tip : nil
            m.offset(p.x - b.midX, p.y - b.midY); if let tip { m.point(to: tip) }
        }
        if let p = try numbers(o, "from", 2).map(point) { guard m.isLine else { throw Problem(text: L("from은 화살표에만 쓴다")) }; m.start = p }
        var spot: CGRect?
        if let t = o["target"] as? String { spot = try Self.find(t, o["nth"] as? Int, in: lines) } else if let b = try numbers(o, "box", 4) { spot = rect(b) }
        if let r = spot {
            if m.isLine || m.tool == .text || m.tool == .counter { throw Problem(text: L("가리키는 곳을 바꾸려면 지우고 새로 넣는다")) }
            m.start = r.origin; m.end = CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    /// 개인정보를 찾아 검게 덮는다.
    func hide() async -> AgentReply {
        editor.settleCrop()
        let before = editor.drawing, a = area.integral
        guard let image = editor.renderer.paperImage(before.untoned, a, Int(a.width), Int(a.height)) else { return .fail(L("그림을 읽지 못했다")) }
        let found = await Privacy.scan(image)
        guard editor.drawing == before else { return .fail(L("그사이 사용자가 그림을 고쳤다. 다시 시도한다")) }
        let covered = before.marks.filter { $0.tool == .pixelate }.map { $0.rect.insetBy(dx: -4, dy: -4) }
        let new = found.map { f in (f, f.rect.offsetBy(dx: a.minX, dy: a.minY)) }.filter { _, r in !covered.contains { $0.contains(r) } }
        if !new.isEmpty {
            editor.checkpoint()
            editor.drawing.marks += new.map { _, r in var m = Mark(tool: .pixelate, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), width: 1); m.style = 2; return m }
        }
        // 무엇을 가렸는지 종류만 알리고 내용은 돌려주지 않는다.
        return AgentReply(body: ["hidden": new.map { ["kind": "\($0.0.kind)", "box": seen($0.1)] as [String: Any] }], image: picture())
    }
}
