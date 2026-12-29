@testable import PeekoCore
import AppKit
import SwiftUI

extension NSWindow {
    /// 점검은 앱을 뒤에 띄워 메뉴가 키를 받지 못한다. 창이 받지 않은 키를 메뉴처럼 넘긴다.
    @discardableResult func press(_ e: NSEvent) -> Bool {
        if performKeyEquivalent(with: e) { return true }
        let f = e.modifierFlags.intersection([.command, .control, .option, .shift])
        guard let a = MenuAct.allCases.first(where: { !$0.key.isEmpty && $0.key == e.charactersIgnoringModifiers?.lowercased() && $0.flags == f }), let run = Desks.job(a, in: self) else { return false }
        run(); return true
    }
}

/// 화면 위 메뉴와 단축키.
@MainActor
enum MenuTest {
    /// 클립보드를 건드리지 않고 불렸는지만 센다.
    final class Sheet: NSTextView {
        var copied = 0, pasted = 0
        override func copy(_ sender: Any?) { copied += 1 }
        override func paste(_ sender: Any?) { pasted += 1 }
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 메뉴에 있어야 할 것과 단축키.
        let app = AppDelegate(), (main, windows, help) = app.mainMenu(), all = main.items.flatMap { $0.submenu?.items ?? [] }
        func label(_ i: NSMenuItem) -> String { let f = i.keyEquivalentModifierMask; return (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + "⌘" + i.keyEquivalent }
        let keys = all.filter { !$0.keyEquivalent.isEmpty }.map(label), want = ["⌘,", "⌘h", "⌥⌘h", "⌘q", "⌘o", "⌘n", "⌘w", "⌘s", "⇧⌘s", "⌘z", "⇧⌘z", "⌘x", "⌘c", "⌘v", "⌘a", "⌘+", "⌘-", "⌘0", "⌘1", "⌃⌘f", "⌘m"]
        check("메뉴에 기본 단축키가 모두 있음", Set(want).isSubset(of: keys), "\(want.filter { !keys.contains($0) })")
        check("메뉴의 단축키가 겹치지 않음", Set(keys).count == keys.count, "\(keys)")
        check("메뉴 여섯 개", main.items.map { $0.submenu?.title } == ["", "파일", "편집", "보기", "윈도우", "도움말"] && windows.title == "윈도우" && help.title == "도움말" && all.allSatisfy { $0.isSeparatorItem || !$0.title.isEmpty }, "")
        let lone = all.filter { !$0.isSeparatorItem && $0.submenu == nil && $0.target != nil && !($0.target as! NSObject).responds(to: $0.action!) }
        check("메뉴마다 할 일이 이어져 있음", lone.isEmpty, "\(lone.map(\.title))")

        func window(_ v: NSView) -> NSWindow {
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1100, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = v; w.orderFrontRegardless(); return w
        }
        // 글자를 골랐으면 글이, 아니면 창이 받는다.
        var done: [MenuAct] = []
        let box = NSView(), text = Sheet(frame: CGRect(x: 0, y: 0, width: 200, height: 40)), anchor = Desks.Anchor(Desk(can: { $0 != .saveAs }, run: { done.append($0) }))
        text.string = "가나다"; box.addSubview(text); box.addSubview(anchor)
        let w = window(box); w.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: 0, length: 2)); Desks.job(.copy, in: w)?()
        let words = text.copied == 1 && done.isEmpty
        text.setSelectedRange(NSRange(location: 3, length: 0)); Desks.job(.copy, in: w)?(); Desks.job(.paste, in: w)?()
        check("고른 글자가 있으면 글을, 없으면 이미지를 복사", words && done == [.copy] && text.copied == 1 && text.pasted == 1, "\(done) \(text.copied) \(text.pasted)")
        check("쓰던 글을 두고 그 아래 그림을 되돌리지 않음", Desks.job(.undo, in: w) == nil, "")
        text.string = ""; Desks.job(.undo, in: w)?(); Desks.job(.save, in: w)?()
        check("글이 비었으면 창이 되돌림", done == [.copy, .undo, .save] && Desks.job(.saveAs, in: w) == nil, "\(done)")
        // 팝업이 앞에 있어도 띄운 창이 받고, 닫은 창의 일감은 남지 않는다.
        let pop = NSPanel(contentRect: CGRect(x: -20000, y: -20000, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: false); pop.isReleasedWhenClosed = false
        w.addChildWindow(pop, ordered: .above); let through = Desks.of(pop) != nil; w.removeChildWindow(pop); pop.close()
        anchor.removeFromSuperview()
        check("팝업에서도 듣고, 치운 뒤에는 듣지 않음", through && Desks.of(w) == nil && Desks.of(pop) == nil, "")
        // 설정처럼 일감이 없는 창의 글 칸.
        let field = NSTextField(string: "파일 이름"); field.frame = CGRect(x: 0, y: 100, width: 200, height: 24); box.addSubview(field); w.makeFirstResponder(field); field.currentEditor()?.selectAll(nil)
        check("설정의 글 칸도 복사와 붙여넣기", Desks.job(.copy, in: w) != nil && Desks.job(.paste, in: w) != nil && Desks.job(.save, in: w) == nil, "")
        w.close()

        // 진짜 편집기.
        let c = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
        let suite = "peeko-menu-\(getpid())".box, store = UserDefaults(suiteName: suite)!; defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: c.makeImage()!, scale: 1, defaults: store), v = CanvasView(editor: e); var saved = 0, copied = 0
        let ew = window(NSHostingView(rootView: EditorView(editor: e, canvas: v, copy: { copied += 1 }, save: { saved += 1 }, pin: {}, saveProject: {}))); await Moment.pass(300)
        func key(_ s: String, _ f: NSEvent.ModifierFlags = .command) -> Bool {
            ew.press(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: ew.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: ["z": 6, "c": 8, "s": 1][s]!)!)
        }
        e.checkpoint(); e.drawing.marks.append(Mark(tool: .rect, start: CGPoint(x: 50, y: 50), end: CGPoint(x: 200, y: 150), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 4))
        e.tool = .text; ew.makeFirstResponder(v)
        let at = v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let m = NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: ew.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if t == .leftMouseDown { v.mouseDown(with: m) } else { v.mouseUp(with: m) }
        }
        await Moment.pass(500)
        if let f = v.field {
            f.insertText("안녕", replacementRange: f.selectedRange()); let wrote = f.string
            f.selectAll(nil); let picks = Desks.job(.copy, in: ew) != nil; f.setSelectedRange(NSRange(location: 2, length: 0))
            _ = key("z"); let gone = f.string, kept = e.drawing.marks.count; _ = key("z", [.command, .shift]); let back = f.string
            check("글을 쓰다가 ⌘Z는 글만 되돌림", wrote == "안녕" && picks && gone.isEmpty && kept == 1 && back == "안녕", "'\(wrote)' '\(gone)' '\(back)' \(kept)")
            _ = key("c"); _ = key("s")
            check("글을 쓰고 바로 ⌘C, ⌘S", copied == 1 && saved == 1, "\(copied) \(saved)")
            v.commitText()
        } else { check("글을 쓰다가 ⌘Z는 글만 되돌림", false, "글 칸이 열리지 않음") }
        ew.makeFirstResponder(v); while e.canUndo, key("z") {}
        check("그림에서 ⌘Z는 그림을 되돌림", e.drawing.marks.isEmpty && e.canRedo && Desks.job(.undo, in: ew) == nil, "\(e.drawing.marks.count)")
        ew.close()

        // 최근에 연 파일.
        let was = OpenedFiles.trial; OpenedFiles.trial = []; defer { OpenedFiles.trial = was }
        let list = RecentMenu { _ in }, menu = list.make(); list.menuNeedsUpdate(menu); let none = menu.items.count == 1 && menu.items[0].action == nil
        for p in ["/a/one.png", "/b/one.png", "/b/two.mov", "/a/one.png"] { OpenedFiles.note(URL(fileURLWithPath: p)) }
        list.menuNeedsUpdate(menu)
        check("최근에 연 파일은 새것부터, 같은 이름은 폴더까지", none && menu.items.map(\.title) == ["one.png — a", "two.mov", "one.png — b", "", "목록 지우기"], "\(menu.items.map(\.title))")
        menu.performActionForItem(at: 4); list.menuNeedsUpdate(menu)
        check("최근 목록 지우기", OpenedFiles.files.isEmpty && menu.items.count == 1, "")
    }
}
