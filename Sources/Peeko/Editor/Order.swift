import AppKit

/// 겹친 표시의 앞뒤 순서.
enum Order: Int, CaseIterable {
    case front, forward, backward, back

    var name: String { [L("맨 앞으로"), L("앞으로"), L("뒤로"), L("맨 뒤로")][rawValue] }
    var symbol: String { ["square.3.layers.3d.top.filled", "square.2.layers.3d.top.filled", "square.2.layers.3d.bottom.filled", "square.3.layers.3d.bottom.filled"][rawValue] }
    var key: String { rawValue < 2 ? "]" : "[" }
    var far: Bool { self == .front || self == .back }

    /// 뒤에서 앞으로 놓인 표시에서 고른 것을 옮긴다. 고른 것끼리의 순서는 지킨다.
    func apply(_ list: [Mark], _ picked: Set<UUID>) -> [Mark] {
        switch self {
        case .front: return list.filter { !picked.contains($0.id) } + list.filter { picked.contains($0.id) }
        case .back: return list.filter { picked.contains($0.id) } + list.filter { !picked.contains($0.id) }
        case .forward: return Self.step(list, picked)
        case .backward: return Self.step(list.reversed(), picked).reversed()
        }
    }
    /// 고른 것에 겹친 표시 가운데 가장 가까운 하나를 넘는다. 겹치지 않은 것은 넘어도 보이는 것이 같아 한 번에 지나간다.
    private static func step(_ list: [Mark], _ picked: Set<UUID>) -> [Mark] {
        let next = list.indices.first { j in !picked.contains(list[j].id) && list[..<j].contains { picked.contains($0.id) && $0.overlaps(list[j]) } }
        guard let next else { return list }
        let low = list[...next]
        return low.filter { !picked.contains($0.id) } + low.filter { picked.contains($0.id) } + list[(next + 1)...]
    }
}

extension Mark {
    /// 그리는 층. 층끼리의 앞뒤는 정해져 있어 순서는 같은 층 안에서만 바뀐다.
    var layer: Int { tool == .image ? 0 : tool == .pixelate ? 1 : tool == .spotlight && !isLens ? 2 : 3 }
    func overlaps(_ m: Mark) -> Bool { touches(m.bounds) && m.touches(bounds) }
}

extension Editor {
    /// 순서를 바꾼 뒤의 표시. 달라지지 않으면 없다.
    func ordered(_ how: Order) -> [Mark]? {
        let ids = picked
        guard !ids.isEmpty else { return nil }
        var out = drawing.marks
        for layer in [0, 1, 3] {   // 스포트라이트는 겹쳐도 앞뒤가 없다.
            let at = out.indices.filter { out[$0].layer == layer }
            for (i, m) in zip(at, how.apply(at.map { out[$0] }, ids)) { out[i] = m }
        }
        return out.map(\.id) == drawing.marks.map(\.id) ? nil : out
    }
    func order(_ how: Order) {
        guard let new = ordered(how) else { return }
        checkpoint()
        drawing.marks = new
        findText()
    }
}

extension CanvasView {
    /// 오른쪽 클릭하거나 ⌃클릭한 표시의 메뉴. 고르지 않은 표시면 먼저 고른다.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard editor.privacy == nil, editor.tool != .crop else { return nil }
        commitText()
        let p = point(event), seen = Set(editor.reachable.map(\.id))
        if !editor.pickedMarks.contains(where: { $0.hit(p, slack: slack) }) {
            guard let m = editor.drawing.top(at: p, slack: slack), seen.contains(m.id) else { return nil }
            editor.selected = m.id
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
        return markMenu()
    }
    func markMenu() -> NSMenu {
        let m = NSMenu(), e = editor
        m.autoenablesItems = false
        for o in Order.allCases {
            let item = RunItem(o.name, o.symbol, key: o.key, o.far ? [.command, .option] : .command) { e.order(o) }
            item.isEnabled = e.ordered(o) != nil
            m.addItem(item)
        }
        if e.group.count > 1 {
            let sub = NSMenu(), parent = NSMenuItem(title: L("정렬"), action: nil, keyEquivalent: "")
            sub.autoenablesItems = false
            for a in Align.lines + (e.group.count > 2 ? Align.gaps : []) {
                if a == .top || a == .across { sub.addItem(.separator()) }
                let item = RunItem(a.name, a.symbol) { e.align(a) }
                item.isEnabled = e.aligned(a) != nil
                sub.addItem(item)
            }
            parent.image = NSImage(systemSymbolName: Align.left.symbol, accessibilityDescription: nil); parent.submenu = sub
            m.addItem(.separator()); m.addItem(parent)
        }
        if e.selectedMark?.tool == .image {
            m.addItem(.separator())
            m.addItem(RunItem(L("오른쪽으로 돌리기"), "rotate.right") { e.turnSelected(.right) })
            m.addItem(RunItem(L("왼쪽으로 돌리기"), "rotate.left") { e.turnSelected(.left) })
            m.addItem(RunItem(L("좌우 뒤집기"), "arrow.left.and.right.righttriangle.left.righttriangle.right") { e.turnSelected(.across) })
            m.addItem(RunItem(L("상하 뒤집기"), "arrow.up.and.down.righttriangle.up.righttriangle.down") { e.turnSelected(.down) })
        }
        m.addItem(.separator())
        m.addItem(RunItem(L("복사"), "doc.on.doc", key: "c", .command) { [weak self] in self?.copyAll() })
        m.addItem(RunItem(L("복제"), "plus.square.on.square", key: "d", .command) { e.duplicateSelected() })
        m.addItem(RunItem(L("삭제"), "trash", key: "\u{8}", []) { e.deleteSelected() })
        return m
    }
    /// ⌘] ⌘[ 로 한 단계, ⌥를 함께 누르면 끝까지.
    func orderKey(_ event: NSEvent) -> Bool {
        let f = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard event.type == .keyDown, [30, 33].contains(event.keyCode), f == .command || f == [.command, .option], !editor.picked.isEmpty, editor.privacy == nil else { return false }
        let up = event.keyCode == 30
        editor.order(f == .command ? (up ? .forward : .backward) : (up ? .front : .back))
        return true
    }
}
