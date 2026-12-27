import AppKit

/// 여러 표시를 함께 고르고 다룬다. 하나만 고르면 selected, 둘 이상이면 group에 담는다.
extension Editor {
    /// 고른 표시 모두.
    var picked: Set<UUID> { selected.map { [$0] } ?? group }
    var pickedMarks: [Mark] { let p = picked; return p.isEmpty ? [] : drawing.marks.filter { p.contains($0.id) } }

    /// 잘라 내어 보이지 않는 표시는 모르는 사이에 지우거나 옮기지 않게 뺀다.
    var reachable: [Mark] { let view = renderer.contentRect(drawing); return drawing.marks.filter { !$0.cropped || $0.bounds.intersects(view) } }

    func pickAll() {
        guard tool != .crop, privacy == nil, !drawing.marks.isEmpty else { return }
        tool = .select
        pick(Set(reachable.map(\.id)))
    }
    func togglePick(_ id: UUID) { pick(picked.symmetricDifference([id])) }
    /// 상자에 닿은 표시. 넣은 이미지는 넓어서 통째로 들어왔을 때만 고른다.
    func inside(_ r: CGRect) -> Set<UUID> {
        Set(reachable.filter { $0.tool == .image ? r.contains($0.rect) : $0.touches(r) }.map(\.id))
    }

    /// 같은 모양의 새 표시로 베낀다. 번호는 이어서 붙인다.
    func copies(of marks: [Mark]) -> [Mark] {
        var n = nextNumber
        return marks.filter { !$0.erased }.map { var m = $0.copy(); if m.tool == .counter { m.number = n; n = min(9999, n + 1) }; return m }
    }
    /// 이미지들을 이만큼 옮겨도 나머지에서 너무 멀어지지 않는 만큼으로 줄인다. 이미지는 화소에 맞춘다.
    func limited(_ d: CGPoint, moving marks: [Mark]) -> CGPoint {
        let images = marks.filter { $0.tool == .image }
        guard !images.isEmpty else { return d }
        let ids = Set(marks.map(\.id))
        var rest = drawing
        rest.marks.removeAll { ids.contains($0.id) }
        let r = renderer.paper(rest), gap = max(r.width, r.height) * 0.25
        var out = d
        for m in images {
            out.x = min(max(out.x, r.minX - gap - m.rect.maxX), r.maxX + gap - m.rect.minX)
            out.y = min(max(out.y, r.minY - gap - m.rect.maxY), r.maxY + gap - m.rect.minY)
        }
        return CGPoint(x: out.x.rounded(), y: out.y.rounded())
    }
}

extension Mark {
    /// 상자가 실제로 칠해진 곳에 닿는지. 비스듬한 선은 빈 모서리로 걸리지 않게 하고, 속이 빈 표시는 테두리를 본다.
    func touches(_ r: CGRect) -> Bool {
        guard bounds.intersects(r) else { return false }
        if r.contains(bounds) { return true }
        let area = CGPath(rect: r, transform: nil)
        func near(_ p: CGPath, _ w: CGFloat) -> Bool { p.copy(strokingWithWidth: max(1, w), lineCap: .round, lineJoin: .round, miterLimit: 10).intersects(area) }
        if isLine { return near(shaft(), width) }
        if isStroke { return near(penPath, strokeWidth) }
        if !bands.isEmpty { return bands.contains { $0.intersects(r) } }
        if hasTail { return badgePath.intersects(area) }
        if tool == .ellipse { let e = CGPath(ellipseIn: rect, transform: nil); return near(e, width) || (filled || sheer) && e.intersects(area) }
        return !isHollow || sheer || !rect.insetBy(dx: width, dy: width).contains(r)
    }
}
