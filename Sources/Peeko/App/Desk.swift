import AppKit
import SwiftUI

/// 화면 위 메뉴와 ⌘ 단축키로 앞의 창에 시키는 일.
enum MenuAct: String, CaseIterable {
    case undo, redo, copy, paste, save, saveAs, saveWork, turn, print, larger, smaller, whole, real

    var title: String {
        switch self {
        case .undo: L("실행 취소"); case .redo: L("다시 실행"); case .copy: L("복사"); case .paste: L("붙여넣기")
        case .save: L("저장"); case .saveAs: L("다른 이름으로 저장…"); case .saveWork: L("이어서 편집할 파일로 저장…"); case .turn: L("완성본으로 열기"); case .print: L("인쇄…")
        case .larger: L("확대"); case .smaller: L("축소"); case .whole: L("전체 보기"); case .real: L("실제 크기")
        }
    }
    var key: String {
        switch self {
        case .undo, .redo: "z"; case .copy: "c"; case .paste: "v"; case .save, .saveWork: "s"; case .saveAs, .turn: ""; case .print: "p"
        case .larger: "+"; case .smaller: "-"; case .whole: "0"; case .real: "1"
        }
    }
    var flags: NSEvent.ModifierFlags { self == .redo || self == .saveWork ? [.command, .shift] : .command }
}

/// 창이 메뉴에서 받아 하는 일. 창마다 하나씩 내놓는다.
struct Desk {
    /// 글 칸에서 되돌리기를 누르면 글 칸이 먼저 받는다. 편집 창의 숫자 칸에서는 창이 받아, 방금 바꾼 값을 되돌린다.
    var fieldUndo = false
    let can: @MainActor (MenuAct) -> Bool, run: @MainActor (MenuAct) -> Void
    /// 창에 따라 달라지는 이름.
    var name: @MainActor (MenuAct) -> String? = { _ in nil }
}

/// 단축키를 단추에 달아 두면 글을 쓰는 중에도 단추가 먼저 가져간다. 메뉴가 한 곳에서 받아, 고른 글자가 있으면 글에 먼저 맡긴다.
@MainActor
enum Desks {
    private static let all = NSMapTable<NSWindow, Anchor>.weakToWeakObjects()

    /// 창 안에 두면 그 창의 일감이 된다. 창이 닫히면 함께 사라진다.
    final class Anchor: NSView {
        var desk: Desk
        init(_ desk: Desk) { self.desk = desk; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow new: NSWindow?) { if let window, Desks.all.object(forKey: window) === self { Desks.all.removeObject(forKey: window) } }
        override func viewDidMoveToWindow() { if let window { Desks.all.setObject(self, forKey: window) } }
    }
    struct Place: NSViewRepresentable {
        let desk: Desk
        func makeNSView(context: Context) -> Anchor { Anchor(desk) }
        func updateNSView(_ v: Anchor, context: Context) { v.desk = desk }
    }

    /// 팝업이 앞에 있으면 그것을 띄운 창의 일감이다.
    static func of(_ window: NSWindow?) -> Desk? {
        var w = window
        while let n = w {
            if n.isSheet { return nil }
            if let a = all.object(forKey: n) { return a.desk }
            w = n.parent
        }
        return nil
    }

    /// 지금 할 수 있으면 할 일을, 아니면 nil을 준다. 메뉴가 흐려지는 것과 눌렀을 때 하는 일이 어긋나지 않게 한 곳에서 정한다.
    static func job(_ a: MenuAct, in window: NSWindow?) -> (() -> Void)? {
        let desk = of(window), text = window?.firstResponder as? NSTextView
        if let text {
            let undo = !text.isFieldEditor || desk?.fieldUndo ?? true
            switch a {
            case .copy where text.selectedRange().length > 0: return { text.copy(nil) }
            case .paste where text.isEditable: return { text.paste(nil) }
            case .undo where undo && text.undoManager?.canUndo == true: return { text.undoManager?.undo() }
            case .redo where undo && text.undoManager?.canRedo == true: return { text.undoManager?.redo() }
            // 쓰던 글을 다 되돌린 다음에 그 아래의 그림까지 되돌리지 않는다.
            case .undo, .redo: if !text.isFieldEditor, !text.string.isEmpty { return nil }
            default: break
            }
        }
        if let desk { return desk.can(a) ? { desk.run(a) } : nil }
        // 저장 창처럼 macOS가 띄운 창은 macOS의 방식으로 받는다.
        guard text == nil, let s: Selector = a == .copy ? #selector(NSText.copy(_:)) : a == .paste ? #selector(NSText.paste(_:)) : nil, NSApp.target(forAction: s) != nil else { return nil }
        return { NSApp.sendAction(s, to: nil, from: nil) }
    }
}

extension EditorView {
    var desk: Desk {
        Desk(can: { [editor, canvas] a in
            switch a {
            case .undo: editor.canUndo
            case .redo: editor.canRedo
            case .paste: canvas.pastes
            case .turn: false
            default: true
            }
        }, run: { [editor, canvas, copy, save, saveAs, saveProject, printOut] a in
            switch a {
            case .undo: editor.undo()
            case .redo: editor.redo()
            case .copy: copy()
            case .paste: _ = canvas.paste(asImage: false)
            case .save: save()
            case .saveAs: saveAs()
            case .saveWork: saveProject()
            case .print: printOut()
            case .turn: break
            case .larger: canvas.zoomStep(1)
            case .smaller: canvas.zoomStep(-1)
            case .whole: canvas.zoomToFit()
            case .real: canvas.zoom(to: 100)
            }
        })
    }
}

extension MovieModel {
    var desk: Desk {
        Desk(can: { [weak self] a in
            // 녹음하거나 내보내는 동안에는 받지 않는다.
            guard let m = self, m.take == nil else { return false }
            switch a {
            case .undo: return m.canUndo
            case .redo: return m.canRedo
            case .saveAs, .real, .print: return false
            case .turn: return m.progress == nil && m.turn != .plain
            case .paste: return m.progress == nil && m.pastes
            default: return m.progress == nil
            }
        }, run: { [weak self] a in
            guard let m = self else { return }
            if [.copy, .save, .saveWork].contains(a) { m.finishWriting(); m.linePen?.leave() }
            switch a {
            case .undo: m.undo()
            case .redo: m.redo()
            case .copy: if m.pickedWords != nil { m.copyNote() } else { m.copy() }
            case .paste: m.pasteNote()
            case .save: m.save()
            case .saveWork: m.saveWork()
            case .larger: m.stretchMore()
            case .smaller: m.stretchLess()
            case .whole: m.stretchNone()
            case .turn: m.turnOver()
            case .saveAs, .real, .print: break
            }
        }, name: { [weak self] a in a == .turn ? self?.turn.offer : nil })
    }
}

/// 직접 연 파일의 목록. 캡처는 캡처 기록에 있으므로 여기에 넣지 않는다.
@MainActor
enum OpenedFiles {
    /// 점검에서는 사용자의 목록 대신 여기에 적는다.
    static var trial: [URL]?
    static var files: [URL] { trial ?? NSDocumentController.shared.recentDocumentURLs }
    static func note(_ url: URL) {
        if trial != nil { trial = [url] + trial!.filter { $0 != url } } else { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
    }
    static func clear() { if trial != nil { trial = [] } else { NSDocumentController.shared.clearRecentDocuments(nil) } }
}

/// 최근에 연 파일. 열 때마다 새로 적는다.
@MainActor
final class RecentMenu: NSObject, NSMenuDelegate {
    private let open: (URL) -> Void
    init(open: @escaping (URL) -> Void) { self.open = open }
    func make() -> NSMenu { let m = NSMenu(); m.delegate = self; return m }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let files = OpenedFiles.files, names = files.map(\.lastPathComponent)
        for u in files {
            let n = u.lastPathComponent, same = names.filter { $0 == n }.count > 1
            let item = BlockItem(same ? "\(n) — \(u.deletingLastPathComponent().lastPathComponent)" : n) { [open] in open(u) }
            let icon = NSWorkspace.shared.icon(forFile: u.path); icon.size = CGSize(width: 16, height: 16); item.image = icon
            menu.addItem(item)
        }
        if files.isEmpty { menu.addItem(withTitle: L("최근에 연 파일 없음"), action: nil, keyEquivalent: ""); return }
        menu.addItem(.separator()); menu.addItem(BlockItem(L("목록 지우기")) { OpenedFiles.clear() })
    }
}
