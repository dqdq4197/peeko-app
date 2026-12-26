@testable import PeekoCore
import AppKit

/// 되돌리거나 다시 실행해도 고른 표시가 남는지 점검한다.
@MainActor
enum UndoTest {
    static func run(base: CGImage, check: (String, Bool, String) -> Void) {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1)
        func box(_ x: CGFloat, _ y: CGFloat) -> Mark { Mark(tool: .rect, start: P(x, y), end: P(x + 80, y + 50), color: red, width: 4) }
        let marks = [box(100, 100), box(240, 180), box(420, 300)], id = marks.map(\.id)
        func fresh() -> Editor { let e = Editor(image: base, scale: 1); e.drawing.marks = marks; e.tool = .select; return e }

        var e = fresh(); e.pick(Set(id)); e.align(.left); e.undo(); let back = e.picked == Set(id) && e.drawing.marks == marks
        e.align(.top); let other = e.drawing.marks; e.undo(); e.redo()
        check("정렬을 되돌려도 선택이 남아 바로 다른 방법으로", back && e.picked == Set(id) && e.drawing.marks == other, "")

        e = fresh(); e.selected = id[1]; e.thickness = 9; e.undo(); let was = e.thickness; e.redo()
        check("막대도 되돌린 모양으로", was == 4 && e.thickness == 9 && e.selected == id[1] && e.drawing.marks[1].width == 9, "\(was) → \(e.thickness)")
        e.undo(); e.thickness = 7; let one = e.drawing.marks[1].width == 7; e.undo()
        check("되돌린 뒤 이어 바꿔도 취소가 따로 쌓임", one && e.drawing.marks == marks && !e.canUndo, "")

        e = fresh(); e.pick([id[0], id[2]]); e.deleteSelected(); let empty = e.picked.isEmpty; e.undo(); let revived = e.picked == [id[0], id[2]]; e.redo()
        check("지운 표시를 되살리면 골라짐", empty && revived && e.picked.isEmpty && e.drawing.marks.map(\.id) == [id[1]], "")

        e = fresh(); e.selected = id[0]; e.duplicateSelected(); let copy = e.selected; e.pick([id[0], copy!]); e.undo()
        check("사라진 표시만 선택에서 빠짐", e.selected == id[0] && e.group.isEmpty, "")

        e = fresh(); e.selected = id[0]; e.thickness = 8; e.selected = nil; e.undo()
        check("고르지 않았으면 되돌려도 그대로", e.picked.isEmpty, "")

        // 잘라 내어 안 보이는 표시는 모르는 사이에 바뀌지 않게 고르지 않는다.
        e = fresh(); e.tool = .crop; e.cropDraft = CGRect(x: 60, y: 60, width: 200, height: 150); e.settleCrop(); e.undo()
        e.pick([id[0], id[2]]); e.redo()
        check("자르기를 다시 실행하면 안 보이는 표시는 빠짐", e.selected == id[0] && e.group.isEmpty, "")
        e.tool = .crop; e.undo(); check("자르는 동안에는 고르지 않음", e.picked.isEmpty, "")

        // 펜은 그린 뒤 고르지 않으므로 다시 실행해도 고르지 않는다.
        e = fresh(); e.tool = .pen; e.checkpoint(); var pen = e.newMark(P(50, 50)); pen.points = [P(50, 50), P(90, 80), P(130, 60)]; e.drawing.marks.append(pen); e.undo(); e.redo(); let quiet = e.picked.isEmpty
        e.tool = .rect; e.checkpoint(); e.drawing.marks.append(box(500, 60)); let new = e.drawing.marks.last!.id; e.selected = new; e.undo(); let gone = e.picked.isEmpty; e.redo()
        check("그리던 표시를 다시 실행하면 그린 직후처럼", quiet && gone && e.selected == new, "")
    }
}
