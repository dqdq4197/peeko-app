@testable import PeekoCore
import AppKit
import SwiftUI

/// 지어낸 개인정보를 그린 그림으로 찾기와 가리기를 점검한다.
@MainActor
enum PrivacyTest {
    // 저장소 검사에서 진짜 키로 오해하지 않도록 이어 붙여 만든다.
    private static let secret = "sk" + "-" + "Tx7" + String(repeating: "aB3dE9", count: 4), hub = "gh" + "p_" + String(repeating: "k4Rm", count: 9)

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        rules(check)
        await editing(dir, check)
    }
    static func rules(_ check: (String, Bool, String) -> Void) {
        func got(_ s: String) -> [String] { let c = Array(s); return Privacy.find(in: s).map { "\($0.kind):" + String(c[$0.range]) } }
        let yes: [(String, [String])] = [
            ("이메일:kim.lee+a@mail.example.co.kr입니다", ["email:kim.lee+a@mail.example.co.kr"]), ("a@b.com, c @ d.org", ["email:a@b.com", "email:c @ d.org"]),
            ("연락처 010-1234-5678", ["phone:010-1234-5678"]), ("01012345678", ["phone:01012345678"]), ("+82 10-1234-5678", ["phone:+82 10-1234-5678"]),
            ("02) 123-4567", ["phone:02) 123-4567"]), ("031–123–4567", ["phone:031–123–4567"]), ("(415) 555-0132", ["phone:(415) 555-0132"]), ("+44 20 7946 0958", ["phone:+44 20 7946 0958"]),
            ("kim(@example.com", ["email:kim(@example.com"]), ("O1O-1234-5678", ["phone:O1O-1234-5678"]),
            ("4111 1111 1111 1111 12/27", ["card:4111 1111 1111 1111"]), ("3782-822463-10005", ["card:3782-822463-10005"]), ("5555555555554444", ["card:5555555555554444"]), ("4111 1111 11l1 1111", ["card:4111 1111 11l1 1111"]),
            ("900101-1234567", ["resident:900101-1234567"]), ("201231-3******", ["resident:201231-3******"]), ("9001011234568", ["resident:9001011234568"]),
            ("KEY=\(secret)", ["key:\(secret)"]), (hub, ["key:\(hub)"]),
        ]
        let missed = yes.filter { got($0.0) != $0.1 }
        check("개인정보 규칙: 찾아야 하는 것", missed.isEmpty, "\(missed.map { "\($0.0) → \(got($0.0))" })")
        let no = ["2026-12-23 14:30:05", "1234 5678 9012 3456", "192.168.100.200", "주문 20261223000123", "₩1,234,567", "@peeko", "버전 0.7.2 (10)", "9001011234567", "991399-1234567", "sk-short", "0000000000000000", "1920×1080", "task-management-board-items", ""]
        let wrong = no.filter { !got($0).isEmpty }
        check("개인정보 규칙: 찾지 않아야 하는 것", wrong.isEmpty, "\(wrong.map { "\($0) → \(got($0))" })")
    }

    private static let lines: [(String, Privacy.Kind?)] = [
        ("Customer details 2026-12-23", nil), ("Mail minsu.kim@example.com today", .email), ("전화 010-1234-5678 으로 연락", .phone),
        ("Card 4111 1111 1111 1111 exp 12/27", .card), ("주민번호 900101-1234567", .resident), ("Token \(hub)", .key),
    ]
    /// 글마다 개인정보가 있는 자리도 함께 돌려준다.
    private static func page(dark: Bool = false, size: CGFloat = 24, repeated: Int = 1) -> (CGImage, [CGRect]) {
        let step = size * 3, count = lines.count * repeated, h = Int(step * CGFloat(count) + 60), w = Int(size * 42)
        let c = Renderer.bitmap(w, h)!
        c.setFillColor(CGColor(gray: dark ? 0.12 : 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var spots: [CGRect] = []
        for n in 0..<count {
            let (s, kind) = lines[n % lines.count], y = CGFloat(h) - 30 - step * CGFloat(n) - size * 1.6
            let text = NSMutableAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(white: dark ? 0.92 : 0.1, alpha: 1)])
            let line = CTLineCreateWithAttributedString(text)
            c.textPosition = CGPoint(x: 40, y: y); CTLineDraw(line, c)
            if kind != nil, let hit = Privacy.find(in: s).first {
                let u = Array(s), a = String(u[..<hit.range.lowerBound]).utf16.count, b = String(u[..<hit.range.upperBound]).utf16.count
                let x0 = CTLineGetOffsetForStringIndex(line, a, nil), x1 = CTLineGetOffsetForStringIndex(line, b, nil)
                spots.append(CGRect(x: 40 + x0 + 1, y: y, width: x1 - x0 - 2, height: size * 0.7))
            }
        }
        return (c.makeImage()!, spots)
    }

    private static func editing(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        for (name, dark, size, times) in [("밝은 화면", false, 24.0, 1), ("어두운 화면", true, 24, 1), ("작은 글자", false, 13, 1), ("긴 스크롤 캡처", false, 24, 9)] {
            let (image, spots) = page(dark: dark, size: size, repeated: times), found = await Privacy.scan(image)
            let covered = spots.filter { s in found.contains { $0.rect.contains(s) } }.count
            // 옆 글자까지 넓게 덮지 않는지도 본다. macOS에 따라 앞 글자 하나까지는 덮을 수 있다.
            let wide = found.filter { f in !spots.contains { f.rect.contains($0) && f.rect.width < $0.width + size * 2 && f.rect.height < size * 1.9 } }, loose = wide.count
            check("이미지에서 찾은 자리(\(name))", covered == spots.count && found.count == spots.count && loose == 0, "\(covered)/\(spots.count), 찾음 \(found.count), 넓음 \(loose) \(wide.map { f in "\(f.text) \(f.rect) \(spots.first { $0.midY > f.rect.minY && $0.midY < f.rect.maxY } ?? .zero)" })")
        }

        let (image, spots) = page()
        let e = Editor(image: image, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        func shot(_ n: String) async { await settle(450); EditorTest.snapshot(host, dir.appendingPathComponent("privacy-\(n).png")) }
        func found() async { for _ in 0..<SelfTest.patient(200) where e.privacy?.looking == true { await Moment.pass(50) } }
        func click(_ p: CGPoint) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let v = NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if t == .leftMouseDown { c.mouseDown(with: v) } else { c.mouseUp(with: v) }
            }
        }
        func key(_ code: UInt16, _ f: NSEvent.ModifierFlags = []) {
            c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        func mid(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
        await settle()

        e.tool = .arrow
        key(46, .shift); let looking = e.privacy?.looking == true
        await found()
        check("⇧M으로 찾고 아직 가리지 않음", looking && e.privacy?.items.count == spots.count && e.privacy?.picked == spots.count && e.drawing.marks.isEmpty && !e.canUndo, "\(e.privacy?.items.count ?? -1)")
        await shot("found")
        click(mid(spots[1])); let one = e.privacy?.picked == spots.count - 1
        click(CGPoint(x: 900, y: 20)); let same = e.privacy?.picked == spots.count - 1 && e.drawing.marks.isEmpty
        e.togglePrivacy(.email); let kind = e.privacy?.picked == spots.count - 2
        await shot("picked")
        e.togglePrivacy(.email)
        check("클릭하거나 종류를 눌러 빼기", one && same && kind && e.privacy?.picked == spots.count - 1, "")
        key(36)
        let marks = e.drawing.marks
        check("고른 곳만 검게 가리기", e.privacy == nil && marks.count == spots.count - 1 && marks.allSatisfy { $0.tool == .pixelate && $0.style == 2 } && !marks.contains { $0.rect.contains(mid(spots[1])) }, "\(marks.count)개")
        let out = e.renderer.export(e.drawing)!
        let black = [0, 2, 3, 4].allSatisfy { i in
            let s = spots[i]
            return stride(from: s.minX, to: s.maxX, by: 3).allSatisfy { x in stride(from: s.minY, to: s.maxY, by: 3).allSatisfy { y in EditorTest.pixel(out, Int(x), Int(y)).prefix(3).allSatisfy { $0 < 4 } } }
        }
        check("내보낸 이미지에 글자가 남지 않음", black, "")
        await shot("hidden")
        e.findPrivacy(); await found()
        check("이미 가린 곳은 빼고 찾기", e.privacy?.items.count == 1 && e.privacy?.covered == spots.count - 1, "")
        key(53); check("Esc로 그만두기", e.privacy == nil && e.drawing.marks == marks, "")
        e.undo(); check("한 번에 되돌리기", e.drawing.marks.isEmpty && !e.canUndo, "")

        e.findPrivacy(); e.tool = .rect; await Moment.pass(1500)
        check("찾는 중에 다른 도구를 쥐면 그만둠", e.privacy == nil && e.tool == .rect, "")
        e.drawing.crop = CGRect(x: 0, y: spots[0].minY - 20, width: CGFloat(image.width), height: 140)
        e.findPrivacy(); await found()
        check("잘라 낸 곳은 찾지 않음", e.privacy?.items.count == 1, "\(e.privacy?.items.count ?? -1)")
        e.stopPrivacy(); e.privacy = PrivacySearch(); await shot("looking")
        e.stopPrivacy(); e.drawing.crop = CGRect(x: 0, y: spots[0].maxY + 14, width: CGFloat(image.width), height: 60)
        e.findPrivacy(); await found(); await shot("none")
        check("찾지 못하면 직접 확인하라고 알림", e.privacy?.items.isEmpty == true && e.privacy?.looking == false, "")
        w.close()
    }
}
