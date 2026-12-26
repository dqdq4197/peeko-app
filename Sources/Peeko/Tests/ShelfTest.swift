@testable import PeekoCore
import AppKit

/// 실제 보관함과 클립보드 대신 임시 폴더로 선반을 점검한다.
@MainActor
enum ShelfTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let folder = dir.appendingPathComponent("shelf-\(getpid())", isDirectory: true), now = Date()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func add(_ i: Int, _ ago: Double) {
            let u = folder.appendingPathComponent(String(format: "s%02d.png", i))
            let shape = [CGRect(x: 0, y: 0, width: 1000, height: 640), CGRect(x: 0, y: 0, width: 200, height: 640), CGRect(x: 0, y: 0, width: 900, height: 200)][i % 3]
            try? Library.writePNG(image.cropping(to: shape) ?? image, to: u, scale: 1)
            try? FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-ago)], ofItemAtPath: u.path)
        }
        let agos: [Double] = [5, 130, 700, 4000, 9000, 20000, 90000, 100000, 180000, 270000, 360000, 450000, 540000, 630000, 720000]
        for (i, a) in agos.enumerated() { add(i, a) }
        try? FileManager.default.copyItem(at: dir.appendingPathComponent("movie.mov"), to: folder.appendingPathComponent("m.mov"))
        try? FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-300)], ofItemAtPath: folder.appendingPathComponent("m.mov").path)

        check("선반 시간 표시", [5, 130, 9000, 180000].map { Shelf.ago(now.addingTimeInterval(-$0), now: now) } == ["방금", "2분 전", "2시간 전", "2일 전"], "")

        let area = CGRect(x: -20000, y: -20000, width: 1440, height: 860)
        var copied: [URL] = [], opened: [URL] = []
        func make(_ f: URL) -> Shelf { let s = Shelf(folder: f, area: area); s.copier = { copied = $0 }; s.opener = { opened.append($0) }; return s }
        func wait(_ ms: Int) async { await Moment.pass(ms) }
        let s = make(folder)
        s.open()
        await wait(900)
        let order = s.pick.order, f = s.panel.frame
        check("선반은 최근 12장만", order.count == 12 && order[0].lastPathComponent == "s00.png" && order[2].lastPathComponent == "m.mov", "\(order.count)장")
        check("선반 자리", abs(f.midX - area.midX) < 1.5 && f.minY >= area.minY && f.width <= area.width && s.panel.alphaValue == 1, "\(f)")
        check("처음에는 방금 찍은 것을 고름", s.pick.list == [order[0]] && s.foot.count == 1, "")
        let frames = order.compactMap { s.cells[$0]?.face.frame }
        check("선반 칸이 겹치지 않음", frames.count == 12 && zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX } && s.row.bounds.contains(frames[11]), "")
        EditorTest.snapshot(s.panel.contentView!, dir.appendingPathComponent("shelf.png"))

        // 화면에 보이는 자리에서 실제로 맞는 뷰를 찾아 누른다.
        func hit(_ i: Int, _ t: NSEvent.EventType, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1, dx: CGFloat = 0) {
            let r = frames[i], p = s.row.convert(CGPoint(x: r.midX + dx, y: r.midY + 20), to: nil)
            guard let v = s.panel.contentView?.hitTest(p), let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: m, timestamp: 0, windowNumber: s.panel.windowNumber, context: nil,
                                                                                      eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
            switch t { case .leftMouseDown: v.mouseDown(with: e); case .leftMouseUp: v.mouseUp(with: e); default: v.mouseDragged(with: e) }
        }
        func click(_ i: Int, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) { hit(i, .leftMouseDown, m, clicks: clicks); hit(i, .leftMouseUp, m, clicks: clicks) }
        func key(_ code: UInt16, _ m: NSEvent.ModifierFlags = [], _ c: String = "") {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: s.panel.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) else { return }
            if m.contains(.command) { _ = s.panel.contentView?.performKeyEquivalent(with: e) } else { s.panel.contentView?.keyDown(with: e) }
        }
        func names(_ i: [Int]) -> [URL] { i.map { order[$0] } }

        click(2); let one = s.pick.list == names([2])
        click(4, .command); let two = s.pick.list == names([2, 4])
        click(4, .command); click(2, .command); let last = s.pick.list == names([2])
        click(4, .shift); let span = s.pick.list == names([2, 3, 4])
        check("선반에서 눌러 고르기", one && two && last && span, "\(one) \(two) \(last) \(span)")
        await wait(250)
        EditorTest.snapshot(s.panel.contentView!, dir.appendingPathComponent("shelf-many.png"))
        hit(3, .leftMouseDown); let kept = s.pick.picked.count == 3
        hit(3, .leftMouseUp); check("여럿 중 하나를 눌렀다 떼면 하나만", kept && s.pick.list == names([3]), "")
        click(1); key(124); let right = s.pick.list == names([2])
        key(124, .shift); let wide = s.pick.list == names([2, 3])
        key(123, .shift); key(115); let home = s.pick.list == names([0])
        key(123); let edge = s.pick.list == names([0])
        key(119); let end = s.pick.list == names([11]) && s.row.visibleRect.contains(frames[11].insetBy(dx: 4, dy: 20))
        check("선반 방향키", right && wide && home && edge && end, "\(right) \(wide) \(home) \(edge) \(end)")
        key(0, .command, "ㅁ"); check("선반 ⌘A(한글 입력 중)", s.pick.picked.count == 12 && s.foot.count == 12, "")

        // 끌기: 고른 것이 모두 파일로 나가고, 밖으로 나가면 비키고, 못 놓으면 돌아온다.
        key(115); click(1, .shift)
        let items = s.dragItems()
        let files = items.compactMap { ($0.item as? NSURL) as URL? }
        check("고른 것을 함께 끌기", files == names([0, 1]) && items.allSatisfy { $0.draggingFrame.width > 20 }, "\(files.count)개")
        s.dragMoved(to: CGPoint(x: s.panel.frame.midX, y: s.panel.frame.midY)); let still = !s.away
        s.dragMoved(to: CGPoint(x: s.panel.frame.midX, y: s.panel.frame.maxY + 40)); await wait(500)
        let gone = s.away && s.panel.ignoresMouseEvents && s.panel.alphaValue < 0.03
        s.dragEnded(delivered: false, keep: false); await wait(900)
        check("끄는 동안 비켰다가 돌아옴", still && gone && !s.closed && !s.panel.ignoresMouseEvents && s.panel.alphaValue == 1 && abs(s.panel.frame.minY - f.minY) < 1, "\(still) \(gone) \(s.panel.alphaValue)")
        s.dragEnded(delivered: true, keep: true); let stays = !s.closed

        // 떠 있는 동안 새로 찍은 것은 맨 앞에 들어오고, 고른 것은 그대로다.
        add(90, -1); await wait(700)
        check("선반에 새 캡처 반영", s.pick.order.count == 12 && s.pick.order[0].lastPathComponent == "s90.png" && s.pick.list == names([0, 1]), "")
        key(36); await wait(500)
        check("Return으로 복사하고 닫기", stays && copied == names([0, 1]) && s.closed && !s.panel.isVisible, "\(copied.count)개")

        let small = dir.appendingPathComponent("shelf-few-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: small, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: small) }
        check("캡처가 없으면 빈 선반", make(small).pick.order.isEmpty, "")
        for n in ["s00.png", "s01.png"] { try? FileManager.default.copyItem(at: folder.appendingPathComponent(n), to: small.appendingPathComponent(n)) }
        let t = make(small); t.open(); await wait(700)
        EditorTest.snapshot(t.panel.contentView!, dir.appendingPathComponent("shelf-few.png"))
        t.edit(t.pick.order[0]); await wait(500)
        check("선반에서 편집하면 닫힘", opened == [t.pick.order[0]] && t.closed && !t.panel.isVisible, "")
        let d = make(small); d.open(); d.dragEnded(delivered: true, keep: false); await wait(500)
        check("다른 앱에 놓으면 닫힘", d.closed && !d.panel.isVisible, "")

        // 열어 두기: 할 일을 마쳐도, 다른 창을 눌러도 남고 직접 닫을 때만 닫힌다.
        let h = make(small); h.open(); await wait(600)
        let a = h.pick.order, before = h.panel.frame, fresh = !h.held
        h.grab(CGPoint(x: before.midX, y: before.minY + 20), ended: false); h.grab(CGPoint(x: before.midX, y: before.minY + 90), ended: false)
        let fixed = h.panel.frame == before
        h.hold(true); opened = []; copied = []
        h.copy([a[0]]); h.edit(a[1])
        let other = KeyPanel.overlay(frame: CGRect(x: -20000, y: -19000, width: 50, height: 50), level: .floating)
        other.makeKeyAndOrderFront(nil); await wait(300)
        let quiet = !h.foot.key && !h.cells[a[0]]!.face.active
        check("열어 두면 복사, 편집, 다른 창에도 남음", fresh && !h.closed && copied == [a[0]] && opened == [a[1]] && quiet, "\(h.closed) \(quiet)")
        EditorTest.snapshot(h.panel.contentView!, dir.appendingPathComponent("shelf-held.png"))
        h.panel.makeKey(); await wait(200); let again = h.foot.key
        h.dragMoved(to: CGPoint(x: before.midX, y: before.maxY + 60)); await wait(400)
        let hidden = h.away && h.panel.alphaValue < 0.03
        h.dragEnded(delivered: true, keep: false); await wait(800)
        check("열어 두면 놓은 뒤 돌아오고 키보드는 돌려줌", again && hidden && !h.closed && h.panel.alphaValue == 1 && !h.panel.ignoresMouseEvents && !h.panel.isKeyWindow, "\(again) \(hidden) \(h.panel.isKeyWindow)")
        check("끌어다 놓은 것에 체크", h.sent == [a[0]] && h.cells[a[0]]!.face.sent && !h.cells[a[1]]!.face.sent, "")
        // 옮기기: 잡은 곳을 따라가고, 화면 밖에 놓으면 안으로 들어온다.
        h.grab(CGPoint(x: before.midX, y: before.minY + 20), ended: false); h.grab(CGPoint(x: before.midX + 200, y: before.minY + 320), ended: false)
        let moved = abs(h.panel.frame.minX - before.minX - 200) < 1 && abs(h.panel.frame.minY - before.minY - 300) < 1
        h.grab(CGPoint(x: before.midX + 3000, y: before.minY + 320), ended: true); await wait(900)
        check("열어 둔 선반 옮기기", fixed && moved && abs(h.panel.frame.maxX - area.maxX) < 1 && abs(h.panel.frame.minY - before.minY - 300) < 1, "\(fixed) \(moved) \(h.panel.frame)")
        try? FileManager.default.copyItem(at: folder.appendingPathComponent("s02.png"), to: small.appendingPathComponent("s02.png")); await wait(700)
        check("열어 둔 선반에 새 캡처가 들어와도 화면 안", h.pick.order.count == 3 && h.sent == [a[0]] && h.panel.frame.maxX <= area.maxX + 1, "\(h.panel.frame)")
        EditorTest.snapshot(h.panel.contentView!, dir.appendingPathComponent("shelf-sent.png"))
        h.panel.makeKey(); await wait(100)
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: h.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!
        _ = h.key(esc); await wait(500)
        check("열어 두어도 Esc로 닫힘", h.closed && !h.panel.isVisible, "")
        let k = make(small); k.open(); await wait(300); k.hold(true); k.hold(false)
        other.makeKeyAndOrderFront(nil); await wait(700)
        check("열어 두기를 끄면 평소처럼 닫힘", k.closed, "")
        other.close()
    }
}
