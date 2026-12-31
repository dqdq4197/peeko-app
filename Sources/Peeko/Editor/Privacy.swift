import SwiftUI
import Vision

/// 이미지 속 글자에서 개인정보로 보이는 곳을 찾는다. 이 Mac 안에서만 읽고 찾은 내용은 어디에도 남기지 않는다.
enum Privacy {
    enum Kind: Int, CaseIterable { case email, phone, card, resident, key, id, bank
        var name: String {
            switch self {
            case .email: L("이메일")
            case .phone: L("전화번호")
            case .card: L("카드번호")
            case .resident: L("주민등록번호")
            case .key: L("비밀 키")
            case .id: L("신분 번호")
            case .bank: L("계좌번호")
            }
        }
    }
    struct Finding: Identifiable, Equatable {
        let id = UUID()
        let kind: Kind
        /// 이미지 좌표(왼쪽 아래 원점).
        var rect: CGRect
        var on = true
        /// 읽은 글과, 두 번 읽어 같았는지. 어디에도 적어 두지 않는다.
        var text = "", sure = true
    }
    struct Hit: Equatable { let kind: Kind, range: Range<Int> }

    // MARK: 규칙

    /// 앞에 있을수록 먼저 본다. 겹치면 먼저 찾은 것만 남긴다.
    private static let patterns: [(Kind, String)] = [
        // 국제 계좌번호(IBAN). 검증 번호까지 맞을 때만 본다.
        (.bank, #"(?<![A-Za-z0-9])[A-Z]{2}\d{2}(?: ?[A-Z0-9]){11,34}(?![A-Za-z0-9])"#),
        // 밑줄은 빈칸이나 붙임표로 읽힐 때가 있다.
        (.key, #"(?<![A-Za-z0-9])(?:sk[-_][A-Za-z0-9_-]{16,}|gh[pousr][_ -][A-Za-z0-9]{20,}|github[_ -]pat[_ -][A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|xox[abeprs]-[A-Za-z0-9-]{10,}|npm_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{30,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{6,}(?:\.[A-Za-z0-9_-]*)?)"#),
        // @ 앞에 괄호가 끼어 읽힐 때가 있다.
        (.email, #"(?i)[a-z0-9][a-z0-9._%+-]*[ (\[{]{0,2}@ ?(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}"#),
        (.resident, #"(?<!\d)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01]) ?- ?[0-9](?:\d{6}|[*•●xX]{4,6})(?![\d])"#),
        (.resident, #"(?<!\d)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])[0-9]\d{6}(?!\d)"#),
        // 나라마다 다른 신분 번호: 미국 SSN, 영국 NI, 브라질 CPF, 스페인 DNI, 중국 신분증.
        (.id, #"(?<![\d-])(?!000|666|9)\d{3}-(?!00)\d{2}-(?!0000)\d{4}(?![\d-])"#),
        (.id, #"(?<![A-Za-z0-9])[A-CEGHJ-PR-TW-Z][A-CEGHJ-NPR-TW-Z] ?\d{2} ?\d{2} ?\d{2} ?[A-D](?![A-Za-z0-9])"#),
        (.id, #"(?<!\d)\d{3}\.\d{3}\.\d{3}-\d{2}(?!\d)"#),
        (.id, #"(?<![A-Za-z0-9])\d{8}-?[A-HJ-NP-TV-Z](?![A-Za-z0-9])"#),
        (.id, #"(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?![\dA-Za-z])"#),
        (.card, #"(?<!\d)(?:\d{4}[- ]{1,3}\d{4}[- ]{1,3}\d{4}[- ]{1,3}\d{4}|3\d{3}[- ]{1,3}\d{6}[- ]{1,3}\d{5}|\d{13,19})(?!\d)"#),
        (.phone, #"(?<![\d])(?:\+?82[-. ]{0,2}(?:\(0\))?0?|0)1[016789][-. ]{0,3}\d{3,4}[-. ]{0,3}\d{4}(?!\d)"#),
        (.phone, #"(?<![\d])(?:\+?82[-. ]{0,2}|\(?0)(?:2|[3-6][1-5]|70|50\d)\)?[-. ]{1,3}\d{3,4}[-. ]{1,3}\d{4}(?!\d)"#),
        // 일본, 영국, 프랑스처럼 나라 번호 없이 적은 것.
        (.phone, #"(?<![\d-])0[789]0-\d{4}-\d{4}(?![\d-])"#),
        (.phone, #"(?<!\d)07\d{3} \d{3} ?\d{3}(?!\d)"#),
        (.phone, #"(?<![\d.])0[1-9](?:[ .]\d{2}){4}(?![\d.])"#),
        (.phone, #"\+\d{1,3}(?:[-. ()]{0,2}\d){7,13}(?!\d)"#),
        (.phone, #"(?<![\d.-])(?:\(\d{3}\) ?|\d{3}[-.])\d{3}[-.]\d{4}(?!\d)"#),
    ]
    private static let rules: [(Kind, NSRegularExpression)] = patterns.map { ($0.0, try! NSRegularExpression(pattern: $0.1)) }

    /// 글자 수를 지키며 숫자 사이에서 잘못 읽기 쉬운 글자와 여러 붙임표를 하나로 맞춘다.
    static func plain(_ s: String) -> [Character] {
        var c = Array(s)
        for i in c.indices {
            switch c[i] {
            case "–", "—", "‐", "‑", "−", "ー", "－", "~": c[i] = "-"
            case "＠": c[i] = "@"
            case "．": c[i] = "."
            case "\u{00A0}", "\t": c[i] = " "
            default: if let n = c[i].wholeNumberValue, (0...9).contains(n), !c[i].isASCII { c[i] = Character(String(n)) }
            }
        }
        let read = c
        func digit(_ i: Int) -> Bool { read.indices.contains(i) && read[i].isASCII && read[i].isNumber }
        func edge(_ i: Int) -> Bool { !read.indices.contains(i) || digit(i) || "- ".contains(read[i]) }
        for i in c.indices where digit(i - 1) && edge(i + 1) || digit(i + 1) && edge(i - 1) {
            if "OoQ".contains(c[i]) { c[i] = "0" } else if "lI|".contains(c[i]) { c[i] = "1" }
        }
        return c
    }

    /// 한 줄에서 찾은 곳. range는 몇 번째 글자인지.
    static func find(in line: String) -> [Hit] {
        let letters = plain(line), text = String(letters), raw = String(Array(line))
        guard text.count == letters.count, raw.count == letters.count else { return [] }
        var out: [Hit] = []
        for (kind, rule) in rules {
            // 키와 계좌번호는 O와 0이 모두 뜻이 있어 바꾸지 않은 글에서 찾는다.
            let s = kind == .key || kind == .bank ? raw : text
            for m in rule.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let r = Range(m.range, in: s) else { continue }
                let a = s.distance(from: s.startIndex, to: r.lowerBound); var range = a..<a + s.distance(from: r.lowerBound, to: r.upperBound)
                if kind == .bank { guard let n = iban(prefix: String(s[r])) else { continue }; range = a..<a + n }
                guard !out.contains(where: { $0.range.overlaps(range) }) else { continue }
                let digits = s[r].compactMap(\.wholeNumberValue)
                if kind == .card, !luhn(digits) { continue }
                // 붙여 쓴 13자리는 주문 번호일 수도 있어 검증 번호까지 맞을 때만 본다.
                if kind == .resident, digits.count == 13, !s[r].contains("-"), !resident(digits) { continue }
                if kind == .id, !person(String(s[r])) { continue }
                out.append(Hit(kind: kind, range: range))
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
    static func luhn(_ d: [Int]) -> Bool {
        guard d.count >= 13, let first = d.first, first != 0, Set(d).count > 1 else { return false }
        return d.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : $1.element * 2 - ($1.element > 4 ? 9 : 0)) } % 10 == 0
    }
    static func resident(_ d: [Int]) -> Bool {
        d.count == 13 && (11 - zip(d, [2, 3, 4, 5, 6, 7, 8, 9, 2, 3, 4, 5]).reduce(0) { $0 + $1.0 * $1.1 } % 11) % 10 == d[12]
    }

    /// 나라마다 정해진 국제 계좌번호의 길이.
    private static let banks: [String: Int] = "NO15 BE16 DK18 FI18 FO18 FK18 GL18 NL18 SD18 MK19 SI19 AT20 BA20 EE20 KZ20 LT20 LU20 MN20 XK20 CH21 HR21 LI21 LV21 BG22 BH22 CR22 DE22 GB22 GE22 IE22 ME22 RS22 VA22 AE23 GI23 IL23 IQ23 OM23 SO23 TL23 AD24 CZ24 ES24 MD24 PK24 RO24 SA24 SE24 SK24 TN24 VG24 LY25 PT25 ST25 IS26 TR26 BI27 DJ27 FR27 GR27 IT27 MC27 MR27 SM27 AL28 AZ28 BY28 CY28 DO28 GT28 HU28 LB28 NI28 PL28 SV28 EG29 PS29 QA29 UA29 BR30 JO30 KW30 MU30 YE30 MT31 SC31 LC32 RU33".split(separator: " ").reduce(into: [:]) { $0[String($1.prefix(2))] = Int($1.suffix(2)) }
    /// 뒤에 이어진 다른 낱말(BIC, EUR)을 뗀 계좌번호의 글자 수. 계좌번호가 아니면 nil.
    static func iban(prefix s: String) -> Int? {
        let c = Array(s)
        guard let want = banks[String(c.prefix(2))] else { return iban(s) ? c.count : nil }
        var n = 0, end = 0
        while end < c.count, n < want { if c[end] != " " { n += 1 }; end += 1 }
        guard n == want, end == c.count || c[end] == " ", iban(String(c[..<end])) else { return nil }
        return end
    }
    static func iban(_ s: String) -> Bool {
        let c = s.filter { $0 != " " }
        guard (15...34).contains(c.count) else { return false }
        return (c.dropFirst(4) + c.prefix(4)).reduce(0) { r, ch in guard let v = Int(String(ch), radix: 36) else { return r }; return (r * (v > 9 ? 100 : 10) + v) % 97 } == 1
    }
    /// 검증 번호가 있는 신분 번호는 맞을 때만 본다.
    static func person(_ s: String) -> Bool {
        let d = s.compactMap(\.wholeNumberValue)
        if s.contains(".") {
            func tail(_ n: Int) -> Int { let r = zip(d.prefix(n), (2...n + 1).reversed()).reduce(0) { $0 + $1.0 * $1.1 } % 11; return r < 2 ? 0 : 11 - r }
            return d.count == 11 && Set(d).count > 1 && tail(9) == d[9] && tail(10) == d[10]
        }
        if d.count == 8, let l = s.last, l.isLetter { return Array("TRWAGMYFPDXBNJZSQVHLCKE")[d.reduce(0) { $0 * 10 + $1 } % 23] == l }
        if s.count == 18 { return Array("10X98765432")[zip(d, [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]).reduce(0) { $0 + $1.0 * $1.1 } % 11] == Character(s.suffix(1).uppercased()) }
        return true
    }

    // MARK: 자리

    static func scan(_ image: CGImage) async -> [Finding] {
        await Task.detached(priority: .userInitiated) {
            var out: [Finding] = [], passed: [UUID: Int] = [:]
            for t in TextIndex.tiles(width: image.width, height: image.height) {
                guard let part = image.cropping(to: t) else { continue }
                // 언어에 따라 잘못 읽는 곳이 달라, 영어로 한 번 더 읽어 놓친 것을 메운다.
                // 레티나 화면의 흐린 글자는 줄여서 보면 읽힌다. 상자는 비율로 받으므로 자리는 그대로 쓴다.
                let passes = [["ko-KR", "en-US"], ["en-US"]].map(reader), small = part.width >= 1400 ? halved(part) : nil
                for r in passes { try? await TextReader.perform([r], on: part) }
                let more = reader(["en-US"]); if let small { try? await TextReader.perform([more], on: small) }
                let up = CGFloat(image.height) - t.maxY
                for (n, r) in (passes + (small == nil ? [] : [more])).enumerated() { for line in r.results ?? [] {
                    // 한 글자만 잘못 읽어도 규칙에서 벗어나므로 다음으로 그럴듯한 글도 본다.
                    for seen in line.topCandidates(3) {
                        for hit in find(in: seen.string) {
                            guard let box = place(hit.range, of: seen, in: part)?.offsetBy(dx: 0, dy: up) else { continue }
                            if let i = out.firstIndex(where: { TextIndex.overlap($0.rect, box) }) {
                                // 뒤에 읽은 것이 앞의 글을 품고 더 길면 앞에서 덜 읽은 것이다.
                                // 빈칸을 놓쳐 이메일 뒤에 다음 낱말이 붙은 것은 받지 않는다.
                                let text = String(Array(seen.string)[hit.range]), longer = text.count - out[i].text.count
                                let whole = longer > 0 && text.range(of: out[i].text).map { hit.kind != .email || text.distance(from: $0.upperBound, to: text.endIndex) < 3 } == true
                                if n == 0 || whole { out[i].rect = out[i].rect.union(box) }
                                if whole { out[i].text = text }
                                if n > 0, passed[out[i].id] != n { out[i].sure = true }
                            } else { let c = Array(seen.string), f = Finding(kind: hit.kind, rect: box, text: String(c[hit.range]), sure: false); passed[f.id] = n; out.append(f) }
                        }
                    }
                } }
            }
            // 위에서 아래로, 왼쪽에서 오른쪽으로.
            return out.sorted { abs($0.rect.midY - $1.rect.midY) > min($0.rect.height, $1.rect.height) / 2 ? $0.rect.midY > $1.rect.midY : $0.rect.minX < $1.rect.minX }
        }.value
    }
    private static func reader(_ langs: [String]) -> VNRecognizeTextRequest {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.recognitionLanguages = langs; r.usesLanguageCorrection = false
        return r
    }
    private static func halved(_ i: CGImage) -> CGImage? {
        let w = i.width / 2, h = i.height / 2
        guard h > 0, let c = Renderer.bitmap(w, h) else { return nil }
        c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
    /// 글자 상자는 하나쯤 어긋나므로 실제로 칠해진 곳에 맞춘다. 덜 가리는 것보다 조금 더 가리는 쪽을 고른다.
    private static func place(_ range: Range<Int>, of seen: VNRecognizedText, in image: CGImage) -> CGRect? {
        let s = seen.string, w = CGFloat(image.width), h = CGFloat(image.height)
        func box(_ r: Range<String.Index>) -> CGRect? {
            (try? seen.boundingBox(for: r)?.boundingBox).map { CGRect(x: $0.minX * w, y: $0.minY * h, width: $0.width * w, height: $0.height * h) }
        }
        let a = s.index(s.startIndex, offsetBy: range.lowerBound), b = s.index(s.startIndex, offsetBy: range.upperBound)
        guard let own = box(a..<b) else { return nil }
        let before = s[..<a].split(separator: " ").compactMap { box($0.startIndex..<$0.endIndex) }
        let after = s[b...].split(separator: " ").compactMap { box($0.startIndex..<$0.endIndex) }
        var r = TextLines.fit(before + [own] + after, in: image)[before.count]
        // 흐린 글은 칠해진 곳을 덜 찾는다. 인식한 것보다 많이 좁아졌으면 그것까지 함께 덮는다.
        if r.width < own.width * 0.85 { r = r.union(own) }
        // 빈칸 없이 붙은 글자와는 틈이 분명하지 않아 두 상자를 모두 덮는다.
        if a > s.startIndex, s[s.index(before: a)] != " ", own.minX < r.minX { r = CGRect(x: own.minX, y: r.minY, width: r.maxX - own.minX, height: r.height) }
        if b < s.endIndex, s[b] != " ", own.maxX > r.maxX { r.size.width = own.maxX - r.minX }
        return r.insetBy(dx: -max(3, r.height * 0.16), dy: -max(2, r.height * 0.14)).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
    }
}

/// 편집기에서 개인정보를 찾는 중이거나, 찾은 곳을 고르는 중인 상태.
struct PrivacySearch: Equatable {
    var looking = true
    var items: [Privacy.Finding] = []
    /// 이미 가려져 있어 보여 주지 않은 수.
    var covered = 0
    var picked: Int { items.filter(\.on).count }
    var kinds: [Privacy.Kind] { Privacy.Kind.allCases.filter { k in items.contains { $0.kind == k } } }
    /// 막대에 늘 보이는 종류와 메뉴에 모으는 종류.
    var front: [Privacy.Kind] { kinds.count > 5 ? Array(kinds.prefix(4)) : kinds }
    var rest: [Privacy.Kind] { Array(kinds.dropFirst(front.count)) }
}

extension Editor {
    /// 이미지에서 찾아 보여 주기만 한다. 가릴지는 직접 고른다.
    func findPrivacy() {
        settleCrop()
        if privacy != nil { return }
        tool = .select; selected = nil; closePanel()
        let d = drawing.untoned, own = paper
        guard let image = renderer.paperKey(d).isEmpty ? renderer.base : renderer.paperImage(d, own, Int(own.width), Int(own.height)) else { return }
        privacy = PrivacySearch()
        let turn = UUID()
        privacyTurn = turn
        Task {
            let found = await Privacy.scan(image)
            // 찾는 동안 그만두었거나 그림을 바꿨으면 버린다.
            guard privacy?.looking == true, privacyTurn == turn else { return }
            let view = renderer.contentRect(drawing)
            var s = PrivacySearch(looking: false)
            for var f in found {
                f.rect = f.rect.offsetBy(dx: own.minX, dy: own.minY)
                guard f.rect.intersects(view) else { continue }
                if drawing.marks.contains(where: { ($0.tool == .pixelate ? $0.rect : $0.patch?.rect)?.insetBy(dx: -4, dy: -4).contains(f.rect) ?? false }) { s.covered += 1 } else { s.items.append(f) }
            }
            privacy = s
        }
    }
    func stopPrivacy() { if privacy != nil { privacy = nil } }
    func togglePrivacy(_ id: UUID) { if let i = privacy?.items.firstIndex(where: { $0.id == id }) { privacy?.items[i].on.toggle() } }
    /// 한 종류를 모두 넣거나 뺀다. 일부만 골라져 있으면 모두 넣는다.
    func togglePrivacy(_ kind: Privacy.Kind) {
        guard var s = privacy else { return }
        let on = s.items.contains { $0.kind == kind && !$0.on }
        for i in s.items.indices where s.items[i].kind == kind { s.items[i].on = on }
        privacy = s
    }
    /// 고른 곳을 검게 덮는다. 실행 취소 한 번으로 모두 되돌아간다.
    func hidePrivacy() {
        guard let s = privacy, !s.looking else { return }
        let picked = s.items.filter(\.on)
        privacy = nil
        guard !picked.isEmpty else { return }
        checkpoint()
        drawing.marks += picked.map { f in
            var m = Mark(tool: .pixelate, start: f.rect.origin, end: CGPoint(x: f.rect.maxX, y: f.rect.maxY), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), width: 1)
            m.style = 2
            return m
        }
    }
}

/// 찾은 종류와 수를 보여 주고 가릴지 정하는 막대.
struct PrivacyBar: View {
    @ObservedObject var editor: Editor
    let focus: () -> Void
    @Still private var still

    var body: some View {
        // 막대가 사라지는 동안에도 마지막 내용을 보여 준다.
        let s = editor.privacy ?? editor.privacyShown
        HStack(spacing: 8) {
            if s.looking {
                ProgressView().controlSize(.small).colorScheme(.dark)
                Text("개인정보를 찾는 중").padding(.trailing, 4)
                button(L("취소"), L("취소  Esc")) { editor.stopPrivacy() }
            } else if s.items.isEmpty {
                Image(systemName: s.covered > 0 ? "checkmark.shield" : "magnifyingglass").foregroundStyle(.white.opacity(0.7)).padding(.leading, 4)
                Text(s.covered > 0 ? "찾은 \(s.covered)곳은 이미 가려져 있습니다. 놓친 곳이 없는지 확인해 주세요" : "찾지 못했습니다. 가릴 곳이 없는지 직접 확인해 주세요")
                button(L("닫기"), L("닫기  Esc")) { editor.stopPrivacy() }
            } else {
                HStack(spacing: 3) {
                    ForEach(s.front, id: \.self) { chip($0, s) }
                    if !s.rest.isEmpty { others(s) }
                }
                Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: 20)
                button(L("취소"), L("취소  Esc")) { editor.stopPrivacy() }
                Button { editor.hidePrivacy(); focus() } label: {
                    Text(s.picked == 0 ? "가리기" : "\(s.picked)곳 가리기").monospacedDigit().contentTransition(still ? .identity : .numericText())
                        .padding(.horizontal, 11).frame(height: 30).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0)).disabled(s.picked == 0).help("검게 덮기  ↩")
            }
        }
        .animation(still ? nil : .snappy(duration: 0.2), value: s)
    }
    private func chip(_ k: Privacy.Kind, _ s: PrivacySearch) -> some View {
        let all = s.items.filter { $0.kind == k }, on = all.filter(\.on).count
        return Button { editor.togglePrivacy(k); focus() } label: {
            HStack(spacing: 5) {
                Image(systemName: on == 0 ? "circle" : on == all.count ? "checkmark.circle.fill" : "minus.circle.fill").font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.palette).foregroundStyle(on == 0 ? Color.white.opacity(0.5) : Color.black.opacity(0.75), Color.orange)
                Text(k.name)
                Text(on == all.count ? "\(on)" : "\(on)/\(all.count)").monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }.fixedSize()   // 막대의 폭이 조금만 모자라도 이름이 꺾이거나 개수가 사라진다.
            .opacity(on == 0 ? 0.65 : 1).padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: on == 0 ? 0 : 0.1)).help(on == all.count ? "\(k.name) 모두 빼기" : "\(k.name) 모두 가리기")
        .accessibilityLabel("\(k.name) \(all.count)곳 중 \(on)곳 가리기").accessibilityAddTraits(on > 0 ? .isSelected : [])
    }
    /// 종류가 많으면 작은 창에서 막대가 잘린다. 뒤의 것은 메뉴에 모은다.
    private func others(_ s: PrivacySearch) -> some View {
        let all = s.items.filter { s.rest.contains($0.kind) }, on = all.filter(\.on).count
        return Menu {
            ForEach(s.rest, id: \.self) { k in
                let n = s.items.filter { $0.kind == k }
                Toggle("\(k.name)  \(n.count)", isOn: Binding { n.allSatisfy(\.on) } set: { _ in editor.togglePrivacy(k); focus() })
            }
        } label: {
            HStack(spacing: 5) {
                Text("그 밖")
                Text(on == all.count ? "\(on)" : "\(on)/\(all.count)").monospacedDigit().foregroundStyle(.white.opacity(0.6))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6))
            }.fixedSize().padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(BarButtonStyle(fill: on == 0 ? 0 : 0.1)).menuIndicator(.hidden).fixedSize()
        .help("그 밖의 종류").accessibilityLabel("그 밖의 종류 \(all.count)곳 중 \(on)곳 가리기")
    }
    private func button(_ title: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button { action(); focus() } label: { Text(title).padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0.1)).help(help)
    }
}
