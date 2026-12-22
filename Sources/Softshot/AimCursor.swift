import AppKit

extension NSCursor {
    /// 커서 주변에만 보이는 짧은 십자. 가운데를 비워 찍을 화소를 가리지 않고, 어두운 테두리로 밝은 화면에서도 보인다.
    static let aim: NSCursor = {
        let side: CGFloat = 33, mid = side / 2, gap: CGFloat = 4, arm: CGFloat = 10
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { _ in
            let path = NSBezierPath()
            path.lineCapStyle = .round
            for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: mid + x * gap, y: mid + y * gap))
                path.line(to: CGPoint(x: mid + x * (gap + arm), y: mid + y * (gap + arm)))
            }
            NSColor(white: 0, alpha: 0.55).setStroke(); path.lineWidth = 3.5; path.stroke()
            NSColor.white.setStroke(); path.lineWidth = 1.5; path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: mid, y: mid))
    }()
}
