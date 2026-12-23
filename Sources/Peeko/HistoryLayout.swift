import AppKit

/// 캡처를 원래 비율대로, 같은 높이로 왼쪽부터 채운다.
final class HistoryLayout: NSCollectionViewLayout {
    static let inset: CGFloat = 20, gap: CGFloat = 16, header: CGFloat = 34, caption: CGFloat = 24, bottom: CGFloat = 78
    /// 선택 테두리가 들어갈 그림 둘레의 여유.
    static let ring: CGFloat = 6
    static let heights: ClosedRange<CGFloat> = 80...280, normal: CGFloat = 128

    var height = normal { didSet { if height != oldValue { invalidateLayout() } } }
    var ratio: (IndexPath) -> CGFloat = { _ in 1.6 }
    private var cells: [[NSCollectionViewLayoutAttributes]] = [], heads: [NSCollectionViewLayoutAttributes] = [], size = CGSize.zero

    /// 아주 길거나 납작한 캡처도 고를 수 있는 폭을 지킨다.
    static func width(ratio: CGFloat, height: CGFloat, room: CGFloat) -> CGFloat {
        min(max(ratio, 0.5) * height, min(height * 2.6, room)).rounded()
    }

    override func prepare() {
        guard let v = collectionView else { return }
        let width = max(200, v.enclosingScrollView?.contentSize.width ?? v.bounds.width), room = width - Self.inset * 2
        cells = []; heads = []
        var y: CGFloat = 12
        for s in 0..<v.numberOfSections {
            let head = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, with: IndexPath(item: 0, section: s))
            head.frame = CGRect(x: Self.inset, y: y, width: room, height: Self.header)
            heads.append(head); y += Self.header
            var x = Self.inset, row: [NSCollectionViewLayoutAttributes] = []
            for i in 0..<v.numberOfItems(inSection: s) {
                let p = IndexPath(item: i, section: s), w = Self.width(ratio: ratio(p), height: height, room: room)
                if x > Self.inset, x + w > width - Self.inset { x = Self.inset; y += height + Self.caption + 14 }
                let a = NSCollectionViewLayoutAttributes(forItemWith: p)
                a.frame = CGRect(x: x - Self.ring, y: y, width: w + Self.ring * 2, height: height + Self.ring * 2 + Self.caption)
                row.append(a); x += w + Self.gap
            }
            cells.append(row); y += height + Self.caption + Self.ring + 22
        }
        size = CGSize(width: width, height: y - 22 + Self.bottom)
    }
    override var collectionViewContentSize: NSSize { size }
    override func shouldInvalidateLayout(forBoundsChange new: NSRect) -> Bool { new.width != size.width }
    override func layoutAttributesForItem(at p: IndexPath) -> NSCollectionViewLayoutAttributes? {
        cells.indices.contains(p.section) && cells[p.section].indices.contains(p.item) ? cells[p.section][p.item] : nil
    }
    override func layoutAttributesForSupplementaryView(ofKind kind: String, at p: IndexPath) -> NSCollectionViewLayoutAttributes? {
        heads.indices.contains(p.section) ? heads[p.section] : nil
    }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        heads.filter { $0.frame.intersects(rect) } + cells.joined().filter { $0.frame.intersects(rect) }
    }

    /// ↑↓: 가장 가까운 윗줄이나 아랫줄에서 가로 위치가 가장 비슷한 것.
    func vertical(from p: IndexPath, down: Bool) -> IndexPath? {
        guard let me = layoutAttributesForItem(at: p)?.frame else { return nil }
        let other = cells.joined().filter { down ? $0.frame.minY > me.minY + 1 : $0.frame.minY < me.minY - 1 }
        guard let line = down ? other.map(\.frame.minY).min() : other.map(\.frame.minY).max() else { return nil }
        return other.filter { abs($0.frame.minY - line) < 1 }.min { abs($0.frame.midX - me.midX) < abs($1.frame.midX - me.midX) }?.indexPath
    }
}
