import AppKit
import AVFoundation
import Vision

/// 캡처 속 글자를 읽어 두고 찾는다. 이 Mac 안에서만 읽고, 캡처를 지우면 읽어 둔 글자도 지운다.
@MainActor
final class TextIndex: ObservableObject {
    /// box는 왼쪽 아래가 원점인 0~1 좌표.
    struct Line: Codable, Equatable { var text: String, box: CGRect }
    struct Entry: Codable { var changed: Double, lines: [Line] }

    @Published private(set) var version = 0
    /// 아직 읽지 않은 수.
    @Published private(set) var left = 0
    private(set) var total = 0
    private let file: URL
    private var entries: [String: Entry] = [:], keys: [String: [String]] = [:]
    private var queue: [HistoryItem] = [], work: Task<Void, Never>?, dirty = false

    init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file), let e = try? PropertyListDecoder().decode([String: Entry].self, from: d) {
            entries = e; keys = e.mapValues { $0.lines.map { TextQuery.key($0.text) } }
        }
    }
    static func beside(_ media: URL) -> TextIndex { TextIndex(file: media.deletingLastPathComponent().appendingPathComponent("text-index.plist")) }

    /// Peeko 안의 것은 이름으로, 고른 폴더의 것은 자리까지 넣어 가린다. 두 곳에 같은 이름이 있을 수 있다.
    private static func name(_ u: URL) -> String { Vault.isSet && u.deletingLastPathComponent().path == Vault.folder.path ? u.path : u.lastPathComponent }

    /// 지운 것은 잊고, 새로 생기거나 다시 저장한 것을 최근 것부터 읽는다.
    func sync(_ items: [HistoryItem], read: Bool = true) {
        let now = Dictionary(items.map { (Self.name($0.url), $0.changed.timeIntervalSinceReferenceDate) }, uniquingKeysWith: { a, _ in a })
        for (name, e) in entries where now[name].map({ abs($0 - e.changed) > 0.001 }) ?? true { entries[name] = nil; keys[name] = nil; dirty = true }
        queue = items.filter { $0.isImage && !Vault.isAway($0.url) && entries[Self.name($0.url)] == nil }
        left = queue.count; total = items.filter(\.isImage).count
        if queue.isEmpty { save() } else if read { start() }
    }
    private func start() {
        guard work == nil else { return }
        work = Task { [weak self] in
            var n = 0
            while let item = self?.queue.first, !Task.isCancelled {
                let lines = await Self.read(item.url)
                guard let self, !Task.isCancelled else { break }
                // 읽는 사이에 지웠거나 다시 저장했으면 버린다.
                guard let i = self.queue.firstIndex(of: item) else { continue }
                self.queue.remove(at: i)
                let name = Self.name(item.url)
                self.entries[name] = Entry(changed: item.changed.timeIntervalSinceReferenceDate, lines: lines)
                self.keys[name] = lines.map { TextQuery.key($0.text) }
                self.left = self.queue.count; self.version += 1; self.dirty = true
                n += 1; if n % 10 == 0 { self.save() }
            }
            self?.save(); self?.work = nil
        }
    }
    /// 창을 닫으면 멈추고, 다음에 이어서 읽는다.
    func stop() { work?.cancel(); work = nil; save() }

    private func save() {
        guard dirty else { return }
        dirty = false
        let e = PropertyListEncoder(); e.outputFormat = .binary
        guard let d = try? e.encode(entries), (try? d.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func matches(_ item: HistoryItem, _ q: TextQuery) -> Bool {
        let name = Self.name(item.url)
        return q.found(in: (keys[name] ?? []) + [TextQuery.key(item.url.deletingPathExtension().lastPathComponent)])
    }
    /// 찾은 말이 들어 있는 줄의 자리.
    func boxes(_ url: URL, _ q: TextQuery) -> [CGRect] {
        let name = Self.name(url)
        guard let e = entries[name], let k = keys[name] else { return [] }
        return zip(e.lines, k).filter { q.touches($0.1) }.map(\.0.box)
    }

    /// 스크롤 캡처처럼 긴 그림은 글자가 뭉개지지 않게 나눠 읽는다.
    nonisolated static func tiles(width: Int, height: Int) -> [CGRect] {
        let side = max(1600, width)
        guard height > side * 2 else { return [CGRect(x: 0, y: 0, width: width, height: height)] }
        var out: [CGRect] = [], y = 0
        while y < height { out.append(CGRect(x: 0, y: y, width: width, height: min(side, height - y))); if y + side >= height { break }; y += side - 160 }
        return out
    }
    nonisolated static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let c = a.intersection(b)
        return !c.isNull && c.width * c.height > 0.5 * min(a.width * a.height, b.width * b.height)
    }
    nonisolated static func read(_ url: URL) async -> [Line] {
        await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
            let H = CGFloat(image.height)
            var out: [Line] = []
            for t in tiles(width: image.width, height: image.height) {
                if Task.isCancelled { return [] }
                guard let part = image.cropping(to: t) else { continue }
                let before = out.count
                let r = VNRecognizeTextRequest()
                r.recognitionLevel = .accurate; r.recognitionLanguages = ["ko-KR", "en-US", "ja-JP", "zh-Hans"]; r.automaticallyDetectsLanguage = true; r.usesLanguageCorrection = true
                try? await TextReader.perform([r], on: part, later: true)
                for o in r.results ?? [] {
                    guard let s = o.topCandidates(1).first?.string else { continue }
                    let b = o.boundingBox, bottom = H - t.maxY
                    out.append(Line(text: s, box: CGRect(x: b.minX, y: (bottom + b.minY * t.height) / H, width: b.width, height: b.height * t.height / H)))
                    // 겹쳐 읽은 곳의 같은 줄은 하나만 남긴다. 조각 끝에서 잘린 쪽이 더 낮으므로 높은 쪽을 고른다.
                    let n = out.count - 1
                    if let same = out[..<before].firstIndex(where: { overlap($0.box, out[n].box) }) {
                        if out[n].box.height > out[same].box.height { out[same] = out[n] }
                        out.remove(at: n)
                    }
                }
            }
            return out
        }.value
    }
}

/// 찾는 말. 대소문자와 띄어쓰기는 보지 않고, 빈칸으로 나눈 말이 모두 있어야 한다.
struct TextQuery: Equatable {
    let raw: String
    /// 한글을 조합하는 중이면 마지막 글자를 다 치지 않은 것으로 본다.
    var typing = false
    private let words: [String]

    init(_ raw: String, typing: Bool = false) {
        self.raw = raw.trimmingCharacters(in: .whitespacesAndNewlines); self.typing = typing
        words = self.raw.split(whereSeparator: \.isWhitespace).map { Self.key(String($0)) }.filter { !$0.isEmpty }
    }
    var isEmpty: Bool { words.isEmpty }

    static func key(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).filter { !$0.isWhitespace }
    }
    func found(in lines: [String]) -> Bool { words.indices.allSatisfy { i in lines.contains { hit(i, $0) } } }
    func touches(_ line: String) -> Bool { words.indices.contains { hit($0, line) } }

    private func hit(_ i: Int, _ line: String) -> Bool {
        let w = words[i]
        guard typing, i == words.count - 1, let last = w.last, let part = Self.jamo(last) else { return line.contains(w) }
        // "영숮"은 "영수증"을 치는 중일 수 있다.
        let head = String(w.dropLast())
        var from = line.startIndex
        while from <= line.endIndex {
            let rest: Substring
            if head.isEmpty { rest = line[from...] }
            else { guard let r = line.range(of: head, range: from..<line.endIndex) else { return false }; rest = line[r.upperBound...]; from = r.lowerBound }
            if rest.prefix(2).compactMap(Self.jamo).joined().hasPrefix(part) { return true }
            if from == line.endIndex { return false }
            from = line.index(after: from)
        }
        return false
    }
    private static let cho = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ").map(String.init), jung = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ").map(String.init)
    private static let jong = ["", "ㄱ", "ㄲ", "ㄱㅅ", "ㄴ", "ㄴㅈ", "ㄴㅎ", "ㄷ", "ㄹ", "ㄹㄱ", "ㄹㅁ", "ㄹㅂ", "ㄹㅅ", "ㄹㅌ", "ㄹㅍ", "ㄹㅎ", "ㅁ", "ㅂ", "ㅂㅅ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"]
    private static let joined = ["ㅘ": "ㅗㅏ", "ㅙ": "ㅗㅐ", "ㅚ": "ㅗㅣ", "ㅝ": "ㅜㅓ", "ㅞ": "ㅜㅔ", "ㅟ": "ㅜㅣ", "ㅢ": "ㅡㅣ"]
    /// 한글이 아니면 nil. 겹모음도 치는 순서대로 푼다.
    static func jamo(_ c: Character) -> String? {
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value else { return nil }
        if (0x3131...0x3163).contains(v) { return joined[String(c)] ?? String(c) }
        // 홀로 친 자음은 호환 매핑을 거치며 첫소리 글자가 된다.
        if (0x1100...0x1112).contains(v) { return cho[Int(v - 0x1100)] }
        if (0x1161...0x1175).contains(v) { let j = jung[Int(v - 0x1161)]; return joined[j] ?? j }
        guard (0xAC00...0xD7A3).contains(v) else { return nil }
        let n = Int(v - 0xAC00), m = jung[n / 28 % 21]
        return cho[n / 588] + (joined[m] ?? m) + jong[n % 28]
    }
}
