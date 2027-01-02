@testable import PeekoCore
import AppKit
import SwiftUI

/// 표시를 복사해 다른 이미지에 붙여넣는 것을 점검한다. 사용자의 클립보드는 건드리지 않고 따로 만든 것을 쓴다.
@MainActor
enum ClipTest {
    private static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static let red = CGColor(srgbRed: 0.9, green: 0.15, blue: 0.2, alpha: 1)
    private static func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat = 8, _ change: (inout Mark) -> Void = { _ in }) -> Mark {
        var m = Mark(tool: t, start: a, end: b, color: red, width: w)
        change(&m)
        return m
    }
    private static func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01 }
    private static func set() -> [Mark] {
        [mark(.rect, P(100, 300), P(300, 380)), mark(.counter, P(100, 200), .zero) { $0.number = 5 }, mark(.counter, P(200, 200), .zero) { $0.number = 6; $0.tail = P(60, -70) },
         mark(.text, P(320, 250), .zero, 5) { $0.text = "여기를 누르세요"; $0.style = 2; $0.tail = P(-30, -60) }]
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "clip-test-\(getpid())", store = UserDefaults.box(suite), pb = NSPasteboard(name: .init("peeko-clip-\(getpid())"))
        defer { store.removePersistentDomain(forName: suite); pb.releaseGlobally(); MarkClip.current = nil }
        func editor(_ w: Int, _ h: Int, _ scale: CGFloat = 1) -> Editor { let e = Editor(image: TurnTest.picture(w, h), scale: scale, defaults: store); e.tool = .select; return e }
        func copy(_ e: Editor) { pb.clearContents(); pb.setData(Project.png(e.renderer.export(e.drawing)!)!, forType: .png); MarkClip.put(e.pickedMarks, from: e, on: pb) }
        let a = editor(600, 400); a.drawing.marks = set(); a.pick(Set(a.drawing.marks.map(\.id))); copy(a)
        let clip = MarkClip.ready(on: pb)!

        let b = editor(600, 400); b.drawing.marks = [mark(.counter, P(500, 50), .zero) { $0.number = 2 }]
        let before = b.drawing, n = b.paste(clip), new = Array(b.drawing.marks.dropFirst())
        check("같은 크기면 같은 자리", n == 4 && zip(new, a.drawing.marks).allSatisfy { near($0.bounds, $1.bounds) && $0.id != $1.id }, "\(n)")
        check("번호는 그 이미지의 다음부터", new.filter { $0.tool == .counter }.map(\.number) == [3, 4], "\(new.map(\.number))")
        check("붙여넣은 것이 골라지고 취소는 한 번", b.picked == Set(new.map(\.id)) && { b.undo(); return b.drawing == before && !b.canUndo }(), "")
        b.redo(); b.paste(clip)
        let again = b.pickedMarks
        check("또 붙여넣으면 비켜 놓음", near(again[0].bounds, new[0].bounds.offsetBy(dx: 14, dy: -14)), "\(again[0].rect)")
        a.paste(clip)
        check("복사한 창에 붙여넣어도 비켜 놓음", near(a.pickedMarks[0].bounds, set()[0].bounds.offsetBy(dx: 14, dy: -14)), "\(a.pickedMarks[0].rect)")

        // 거듭 붙여넣어도 겹쳐 숨지 않고, 닫은 창의 횟수를 새 창이 물려받지 않는다.
        for (w, h) in [(300, 200), (600, 400), (2000, 1400)] {
            let e = editor(w, h); var spots = Set<String>(), seen = true
            for _ in 0..<30 { e.paste(clip); let x = e.pickedMarks[0].bounds; spots.insert("\(Int(x.minX * 10)),\(Int(x.minY * 10))"); seen = seen && e.pickedMarks.allSatisfy { $0.bounds.intersects(e.renderer.contentRect(e.drawing)) } }
            check("30번 붙여넣어도 모두 다른 자리 \(w)×\(h)", spots.count == 30 && seen, "\(spots.count)곳")
        }
        var starts = Set<String>()
        for _ in 0..<20 { autoreleasepool { let e = editor(600, 400); e.paste(clip); starts.insert("\(e.pickedMarks[0].rect)") } }
        check("새로 연 창에는 늘 처음 자리", starts == ["\(set()[0].rect)"], "\(starts.count)가지")

        // 배율이 다른 화면: 보던 크기와 왼쪽 위에서 잰 자리를 지킨다.
        // 배율이 적히지 않은 큰 이미지의 표시도 붙인 곳에서 같은 굵기다.
        let vast = editor(4000, 2400, 1); vast.tool = .arrow; let thin = vast.newMark(CGPoint(x: 900, y: 900)); vast.drawing.marks = [thin]; vast.selected = thin.id; copy(vast)
        let shot = editor(2000, 1400, 2); if let big = MarkClip.ready(on: pb) { shot.paste(big) }
        check("큰 이미지에서 복사한 표시도 굵기 그대로", shot.pickedMarks.first.map { abs($0.width / shot.unit - thin.width / vast.unit) < 0.01 } == true, "\(thin.width / vast.unit) \(shot.pickedMarks.first?.width ?? 0)")
        let c = editor(2000, 1400, 2); c.paste(clip)
        let r = c.pickedMarks[0]
        check("레티나 이미지에서도 보던 크기", r.width == 16 && near(r.rect, CGRect(x: 200, y: 1200, width: 400, height: 160)), "\(r.rect) \(r.width)")
        // 작은 이미지, 자른 이미지
        for (name, e, crop) in [("작은 이미지", editor(300, 200), nil), ("자른 이미지", editor(900, 700), CGRect(x: 500, y: 100, width: 350, height: 250))] as [(String, Editor, CGRect?)] {
            e.drawing.crop = crop; e.paste(clip)
            let view = e.renderer.contentRect(e.drawing).insetBy(dx: -1, dy: -1)
            check("\(name)에서도 안에 들어옴", e.pickedMarks.count == 4 && e.pickedMarks.allSatisfy { view.contains($0.bounds) }, "\(e.pickedMarks.map(\.bounds))")
        }
        // 원본을 가리킨 꼬리와 고친 글자의 바탕
        let t = c.pickedMarks[3], s = set()[3]
        check("꼬리와 글자 크기도 함께", abs(t.tail.x - s.tail.x * 2) < 0.01 && abs(t.fontSize - s.fontSize * 2) < 0.01 && t.text == s.text, "")
        let gone = editor(600, 400); gone.drawing.marks = [mark(.text, P(50, 50), .zero) { $0.patch = Patch(rect: CGRect(x: 40, y: 40, width: 60, height: 30), image: TurnTest.picture(60, 30)) }]
        gone.pick([gone.drawing.marks[0].id]); copy(gone)
        check("지우기만 한 글은 담지 않음", MarkClip.ready(on: pb) == nil, "")

        // 넣은 이미지
        let i = editor(600, 400); i.insert([Insert(image: TurnTest.picture(200, 100), scale: 1)], .right); i.turnSelected(.right); copy(i)
        let j = editor(600, 400); j.drawing.crop = CGRect(x: 0, y: 0, width: 300, height: 400)
        if let clip = MarkClip.ready(on: pb) { j.paste(clip) }
        let m = j.selectedMark
        check("넣은 이미지도 돌린 채로", m?.tool == .image && m?.turn == .right && j.drawing.crop == nil && j.drawing.cut?.width == 300 && m.map { $0.rect == $0.rect.integral } == true, "\(m?.rect ?? .zero)")

        // ⌘V와 ⇧⌘V, 다른 것을 복사한 뒤
        let k = editor(600, 400), canvas = CanvasView(editor: k); canvas.board = pb
        a.pick([a.drawing.marks[0].id]); copy(a)
        let one = canvas.paste(asImage: false) && k.drawing.marks.map(\.tool) == [.rect]
        let two = canvas.paste(asImage: true)
        for _ in 0..<SelfTest.patient(100) where k.drawing.marks.count < 2 { await Moment.pass(20) }
        check("⌘V는 표시, ⇧⌘V는 이미지", one && two && k.drawing.marks.map(\.tool) == [.rect, .image], "\(k.drawing.marks.map(\.tool))")
        pb.clearContents(); pb.setData(Project.png(TurnTest.picture(80, 60))!, forType: .png)
        let l = editor(600, 400), other = CanvasView(editor: l); other.board = pb
        _ = other.paste(asImage: false)
        for _ in 0..<SelfTest.patient(100) where l.drawing.marks.isEmpty { await Moment.pass(20) }
        check("그 뒤에 다른 이미지를 복사하면 그 이미지", l.drawing.marks.map(\.tool) == [.image], "\(l.drawing.marks.map(\.tool))")
        a.selected = nil; copy(a)
        check("고른 것이 없으면 이미지만", MarkClip.ready(on: pb) == nil && pb.types?.allSatisfy { !$0.rawValue.contains("peeko") } == true, "")
    }

    /// 창 두 개를 띄우고 실제 단축키로 옮긴다.
    static func live(dir: URL, check: (String, Bool, String) -> Void) async {
        func nap(_ ms: Int) async { await Moment.pass(ms) }
        let suite = "clip-live-\(getpid())", store = UserDefaults.box(suite), pb = NSPasteboard(name: .init("peeko-clip-live-\(getpid())"))
        defer { store.removePersistentDomain(forName: suite); pb.releaseGlobally(); MarkClip.current = nil }
        func open(_ w: Int, _ h: Int) -> (Editor, CanvasView, NSWindow) {
            let e = Editor(image: TurnTest.picture(w, h), scale: 1, defaults: store), c = CanvasView(editor: e), bar = TitleBar()
            c.board = pb
            let n = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            n.isReleasedWhenClosed = false
            bar.attach(n, content: EditorView(editor: e, canvas: c, copy: { pb.clearContents(); pb.setData(Project.png(e.renderer.export(e.drawing)!)!, forType: .png); MarkClip.put(e.pickedMarks, from: e, on: pb) }, save: {}, pin: {}, saveProject: {}, bar: bar))
            n.center(); AppWindows.present(n); n.makeFirstResponder(c)
            return (e, c, n)
        }
        func key(_ w: NSWindow, _ s: String, _ code: UInt16, _ f: NSEvent.ModifierFlags) {
            _ = w.press(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
        }
        let (a, _, one) = open(900, 600); await nap(500)
        a.drawing.marks = set(); a.tool = .select; a.pickAll(); await nap(200)
        key(one, "c", 8, .command); await nap(300)
        let (b, _, two) = open(1100, 700); await nap(600)
        key(two, "v", 9, .command); await nap(500)
        EditorTest.snapshot(two.contentView!, dir.appendingPathComponent("live-clip.png"))
        check("한 창에서 ⌘C, 다른 창에서 ⌘V", b.drawing.marks.count == 4 && b.picked.count == 4 && a.drawing.marks.count == 4, "\(b.drawing.marks.count)")
        key(two, "z", 6, .command); await nap(300)
        check("⌘Z 한 번으로 붙여넣기 취소", b.drawing.marks.isEmpty, "\(b.drawing.marks.count)")
        one.close(); two.close()
    }
}
