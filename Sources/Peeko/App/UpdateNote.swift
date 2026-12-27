import AppKit

/// 업데이트 창에 보여 줄 바뀐 내용. CHANGELOG.md의 글을 제목과 설명으로 나눠 한눈에 훑게 한다.
enum UpdateNote {
    static func text(_ source: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, before: CGFloat, line: CGFloat) {
            let p = NSMutableParagraphStyle(), first = out.length == 0
            p.paragraphSpacingBefore = first ? 0 : before; p.lineSpacing = line
            p.firstLineHeadIndent = 8; p.headIndent = 8; p.tailIndent = -8
            p.lineBreakStrategy = .hangulWordPriority
            let t = NSMutableAttributedString(string: first ? "" : "\n")
            t.append(inline(s, size, weight)); t.addAttributes([.foregroundColor: color, .paragraphStyle: p], range: NSRange(location: 0, length: t.length))
            // 줄바꿈 글자는 앞 문단의 것이라 앞 문단의 모양을 따른다.
            if !first, let old = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) { t.addAttribute(.paragraphStyle, value: old, range: NSRange(location: 0, length: 1)) }
            out.append(t)
        }
        var headed = false
        for raw in source.components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("#") {
                add(String(l.drop { $0 == "#" || $0 == " " }), 11, .semibold, .controlAccentColor, before: 24, line: 0); headed = true; continue
            }
            let item = l.hasPrefix("- "), s = item ? String(l.dropFirst(2)) : l
            // "**제목.** 설명"
            if item, s.hasPrefix("**"), let end = s.dropFirst(2).range(of: "**") {
                var title = String(s[s.index(s.startIndex, offsetBy: 2)..<end.lowerBound])
                if title.hasSuffix(".") { title.removeLast() }
                add(title, 13, .semibold, .labelColor, before: headed ? 8 : 18, line: 1)
                let rest = s[end.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { add(rest, 12, .regular, .secondaryLabelColor, before: 4, line: 3) }
            } else { add(s, 12, .regular, .secondaryLabelColor, before: 14, line: 3) }
            headed = false
        }
        return out
    }
    /// 글 안의 굵게, 코드, 링크 표시.
    private static func inline(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSAttributedString {
        guard let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
        }
        let out = NSMutableAttributedString()
        for r in a.runs {
            let kind = r.inlinePresentationIntent ?? []
            var at: [NSAttributedString.Key: Any] = [.font: kind.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: weight)
                : NSFont.systemFont(ofSize: size, weight: kind.contains(.stronglyEmphasized) ? .semibold : weight)]
            if let u = r.link { at[.link] = u }
            out.append(NSAttributedString(string: String(a[r.range].characters), attributes: at))
        }
        return out
    }
}
