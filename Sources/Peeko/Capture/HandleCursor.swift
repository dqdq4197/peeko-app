import AppKit

extension AreaMath.Handle {
    /// 이 손잡이를 끌 수 있는 방향을 알려 주는 커서.
    @MainActor var cursor: NSCursor {
        if x == 0, y == 0 { return .openHand }
        guard #available(macOS 15, *) else { return y == 0 ? .resizeLeftRight : x == 0 ? .resizeUpDown : .crosshair }
        let position: NSCursor.FrameResizePosition = switch (x, y) {
        case (-1, 1): .topLeft
        case (0, 1): .top
        case (1, 1): .topRight
        case (1, 0): .right
        case (1, -1): .bottomRight
        case (0, -1): .bottom
        case (-1, -1): .bottomLeft
        default: .left
        }
        return .frameResize(position: position, directions: .all)
    }
}
