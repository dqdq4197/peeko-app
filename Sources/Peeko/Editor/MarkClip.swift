import AppKit

/// 복사해 둔 표시. 클립보드에는 완성된 이미지만 넣고 표시는 앱 안에 둔다.
/// 가리기 전의 이미지나 고치기 전의 글이 클립보드를 거쳐 다른 앱으로 새지 않는다.
@MainActor
final class MarkClip {
    static var current: MarkClip?
    let marks: [Mark]
    /// 복사할 때 보이던 자리와 표시의 1pt가 차지하던 화소.
    let view: CGRect, unit: CGFloat
    /// 함께 넣은 이미지의 클립보드 번호. 그 뒤에 다른 것을 복사했으면 쓰지 않는다.
    private let board: NSPasteboard.Name, change: Int
    /// 창마다 붙여넣은 횟수. 같은 자리에 겹쳐 숨지 않게 조금씩 비켜 놓는다.
    private var pasted: [UUID: Int] = [:]

    private init(_ e: Editor, _ marks: [Mark], _ pb: NSPasteboard) {
        self.marks = marks; view = e.renderer.contentRect(e.drawing); unit = e.unit
        board = pb.name; change = pb.changeCount
        pasted[e.tag] = 1
    }
    /// 이미지를 클립보드에 넣은 바로 뒤에 부른다. 담은 표시의 수를 돌려준다.
    @discardableResult static func put(_ marks: [Mark], from e: Editor, on pb: NSPasteboard) -> Int {
        let kept = marks.filter { !$0.erased }
        current = kept.isEmpty ? nil : MarkClip(e, kept, pb)
        return kept.count
    }
    static func ready(on pb: NSPasteboard) -> MarkClip? { current.flatMap { $0.board == pb.name && $0.change == pb.changeCount ? $0 : nil } }

    func turn(for e: Editor) -> Int { let n = pasted[e.tag] ?? 0; pasted[e.tag] = n + 1; return n }
}

extension CGRect {
    /// 이 자리를 view 안으로 들이려면 옮길 만큼. 더 크면 왼쪽 위를 맞춘다.
    func nudge(into view: CGRect) -> CGPoint {
        CGPoint(x: width > view.width ? view.minX - minX : max(0, view.minX - minX) - max(0, maxX - view.maxX),
                y: height > view.height ? view.maxY - maxY : max(0, view.minY - minY) - max(0, maxY - view.maxY))
    }
}

extension Mark {
    /// 원점을 두고 k배로. 굵기와 글자 크기, 꼬리까지 함께 바뀐다.
    func scaled(_ k: CGFloat) -> Mark {
        func by(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * k, y: p.y * k) }
        var m = self
        m.start = by(start); m.end = by(end); m.points = points.map(by); m.tail = by(tail)
        m.width = tool == .image || tool == .pointer ? width : width * k; m.wrap = wrap * k
        return m
    }
}

extension Editor {
    /// 복사한 표시를 같은 자리에 놓고 고른 채로 둔다. 자리는 이미지의 왼쪽 위에서 재고, 화면에서 보던 크기를 지킨다.
    @discardableResult func paste(_ clip: MarkClip) -> Int {
        settleCrop()
        var d = drawing, new = copies(of: clip.marks)
        let images = new.filter { $0.tool == .image }
        // 이미지가 섞여 있으면 종이가 넓어질 수 있어, 이미지를 넣을 때처럼 자른 곳을 먼저 떼어 낸다.
        if !images.isEmpty {
            guard d.bakeCrop(renderer) else { HUD.show(L("자르기를 되돌린 뒤에 붙여넣어 주세요")); return 0 }
            guard d.marks.filter({ $0.tool == .image }).count + images.count <= Renderer.maxInserts else { HUD.show(L("이미지를 더 넣을 수 없습니다")); return 0 }
        }
        let view = renderer.contentRect(d)
        func box(_ m: [Mark]) -> CGRect { m.dropFirst().reduce(m[0].bounds) { $0.union($1.bounds) } }
        let was = box(new)
        // 이미지보다 크면 들어갈 만큼만 줄인다.
        let k = unit / clip.unit, f = k * min(1, view.width / (was.width * k), view.height / (was.height * k))
        new = new.map { $0.scaled(f) }
        var move = CGPoint(x: view.minX - clip.view.minX * f, y: view.maxY - clip.view.maxY * f)
        // 여백에 놓았던 표시는 여백에 두되, 아예 안 보이는 곳이면 안으로 들인다.
        let at = box(new).offsetBy(dx: move.x, dy: move.y)
        if clip.view.contains(was) || !at.intersects(renderer.outputRect(d)) {
            let n = at.nudge(into: view)
            move.x += n.x; move.y += n.y
        }
        // 거듭 붙여넣으면 자리를 잡은 다음에 비켜 놓는다. 여덟 번마다 반 칸 옆에서 다시 시작한다.
        // 넘칠 것 같으면 반대쪽으로 가고, 양쪽 다 모자라면 조금씩만 비켜 이미지 밖으로 사라지지 않게 한다.
        let turn = clip.turn(for: self), here = box(new).offsetBy(dx: move.x, dy: move.y), small = min(14 * scale, min(view.width, view.height) / 48)
        func aside(_ n: CGFloat, _ ahead: CGFloat, _ behind: CGFloat) -> CGFloat {
            let far = n * 14 * scale
            return far <= ahead ? far : far <= behind ? -far : n * small
        }
        let round = CGFloat(turn % 8), extra = CGFloat(turn / 8 % 8) / 2
        move.x += aside(round + extra, view.maxX - here.maxX, here.minX - view.minX)
        move.y -= aside(round, here.minY - view.minY, view.maxY - here.maxY)
        for i in new.indices {
            new[i].offset(move.x, move.y)
            if new[i].tool == .image { new[i].place = new[i].rect.integral }
            new[i].cropped = false
        }
        d.marks += new
        guard images.isEmpty || Self.fits(renderer.paper(d)) else { HUD.show(L("너무 커져서 붙여넣을 수 없습니다")); return 0 }
        if !images.isEmpty { renderer.warm(d) }
        checkpoint()
        drawing = d
        if new.contains(where: { $0.tool == .counter }) { chosenNumber = nil }
        pick(Set(new.map(\.id)))
        findText()
        return new.count
    }
}

extension CanvasView {
    /// 붙여넣을 것이 있는지.
    var pastes: Bool { MarkClip.ready(on: board) != nil || Self.holdsImage(board) }
    /// ⌘V. 표시를 복사해 두었으면 표시를, 아니면 이미지를 넣는다. ⇧를 누르면 늘 이미지로 넣는다.
    func paste(asImage: Bool) -> Bool {
        guard !asImage, let clip = MarkClip.ready(on: board) else {
            guard Self.holdsImage(board) else { return false }
            take(board, side: nil, at: nil)
            return true
        }
        let n = editor.paste(clip)
        if n > 0 { HUD.show(L("표시 \(n)개를 붙여넣었습니다. 이미지로 넣으려면 ⇧⌘V")) }
        window?.makeFirstResponder(self)
        needsDisplay = true
        return true
    }
}
