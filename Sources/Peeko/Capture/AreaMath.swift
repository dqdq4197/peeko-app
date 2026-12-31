import Foundation

/// 선택 영역 계산. 좌표는 왼쪽 아래 원점, pt 단위 정수로 맞춘다.
enum AreaMath {
    /// 움직이는 변. -1은 왼쪽/아래, 1은 오른쪽/위, 0은 고정. 둘 다 0이면 전체 이동.
    struct Handle: Equatable { var x: Int, y: Int; static let move = Handle(x: 0, y: 0) }

    static let ratios: [(name: String, value: CGFloat?)] =
        [(L("자유"), nil), ("1:1", 1), ("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]

    /// 고정된 모서리 a에서 p까지. 비율이 있으면 화면을 벗어나지 않는 선에서 맞춘다.
    static func rect(from a: CGPoint, to p: CGPoint, ratio: CGFloat?, in b: CGRect) -> CGRect {
        let q = CGPoint(x: min(max(p.x, b.minX), b.maxX), y: min(max(p.y, b.minY), b.maxY))
        guard let ratio else {
            return CGRect(x: min(a.x, q.x), y: min(a.y, q.y), width: abs(a.x - q.x), height: abs(a.y - q.y)).integral.intersection(b)
        }
        let left = p.x < a.x, down = p.y < a.y
        var w = max(abs(p.x - a.x), abs(p.y - a.y) * ratio)
        w = min(w, left ? a.x - b.minX : b.maxX - a.x, (down ? a.y - b.minY : b.maxY - a.y) * ratio)
        let size = CGSize(width: w.rounded(.down), height: (w / ratio).rounded(.down))
        return CGRect(x: (left ? a.x - size.width : a.x).rounded(), y: (down ? a.y - size.height : a.y).rounded(),
                      width: size.width, height: size.height)
    }

    static func move(_ r: CGRect, by d: CGPoint, in b: CGRect) -> CGRect {
        CGRect(x: min(max(r.minX + d.x, b.minX), b.maxX - r.width).rounded(),
               y: min(max(r.minY + d.y, b.minY), b.maxY - r.height).rounded(), width: r.width, height: r.height)
    }

    /// 잡은 곳(왼쪽 아래 0, 오른쪽 위 1)이 p에 오게 놓는다. 들어갈 자리가 작으면 비율을 지키며 줄인다.
    static func carry(_ size: CGSize, hold: CGPoint, at p: CGPoint, in b: CGRect) -> CGRect {
        let k = min(1, b.width / max(1, size.width), b.height / max(1, size.height))
        let w = k < 1 ? (size.width * k).rounded(.down) : size.width, h = k < 1 ? (size.height * k).rounded(.down) : size.height
        return move(CGRect(x: p.x - w * hold.x, y: p.y - h * hold.y, width: w, height: h), by: .zero, in: b)
    }

    static func resize(_ r: CGRect, _ h: Handle, to p: CGPoint, ratio: CGFloat?, in b: CGRect) -> CGRect {
        let fixed = CGPoint(x: h.x < 0 ? r.maxX : r.minX, y: h.y < 0 ? r.maxY : r.minY)
        if h.x != 0, h.y != 0 { return rect(from: fixed, to: p, ratio: ratio, in: b) }
        guard let ratio else {
            return h.x != 0 ? rect(from: CGPoint(x: fixed.x, y: r.minY), to: CGPoint(x: p.x, y: r.maxY), ratio: nil, in: b)
                            : rect(from: CGPoint(x: r.minX, y: fixed.y), to: CGPoint(x: r.maxX, y: p.y), ratio: nil, in: b)
        }
        // 변을 끌면 반대쪽 변은 두고 나머지 방향은 가운데를 기준으로 늘린다.
        if h.x != 0 {
            let left = p.x < fixed.x
            let w = min(abs(p.x - fixed.x), left ? fixed.x - b.minX : b.maxX - fixed.x, b.height * ratio).rounded(.down)
            let size = CGSize(width: w, height: (w / ratio).rounded(.down))
            return move(CGRect(origin: CGPoint(x: left ? fixed.x - w : fixed.x, y: r.midY - size.height / 2), size: size), by: .zero, in: b)
        }
        let down = p.y < fixed.y
        let t = min(abs(p.y - fixed.y), down ? fixed.y - b.minY : b.maxY - fixed.y, b.width / ratio).rounded(.down)
        let size = CGSize(width: (t * ratio).rounded(.down), height: t)
        return move(CGRect(origin: CGPoint(x: r.midX - size.width / 2, y: down ? fixed.y - t : fixed.y), size: size), by: .zero, in: b)
    }

    /// 가운데를 유지하며 비율을 바꾼다.
    static func fit(_ r: CGRect, ratio: CGFloat, in b: CGRect) -> CGRect {
        let w = min(r.width, b.width, b.height * ratio).rounded(.down), h = (w / ratio).rounded(.down)
        return move(CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), by: .zero, in: b)
    }

    /// 가운데를 유지하며 숫자로 정한 크기로 바꾼다. 화면보다 크면 줄이고, 비율이 있으면 바꾼 쪽에 맞춘다.
    static func sized(_ r: CGRect, width: CGFloat?, height: CGFloat?, ratio: CGFloat?, in b: CGRect) -> CGRect {
        var w = min(max(width ?? r.width, 10), b.width), h = min(max(height ?? r.height, 10), b.height)
        if let ratio {
            w = min(width != nil ? w : h * ratio, b.width, b.height * ratio).rounded(.down)
            h = max(1, (w / ratio).rounded(.down))
        }
        return move(CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), by: .zero, in: b)
    }

    /// 손잡이 근처면 그 손잡이, 안쪽이면 이동, 바깥이면 nil(새로 그리기).
    static func handle(at p: CGPoint, of r: CGRect, reach: CGFloat = 8) -> Handle? {
        guard !r.isEmpty, r.insetBy(dx: -reach, dy: -reach).contains(p) else { return nil }
        // 작은 영역에서도 가운데를 잡아 옮길 수 있게 안쪽 판정을 줄인다.
        let ix = min(reach, r.width / 4), iy = min(reach, r.height / 4)
        return Handle(x: p.x < r.minX + ix ? -1 : p.x > r.maxX - ix ? 1 : 0, y: p.y < r.minY + iy ? -1 : p.y > r.maxY - iy ? 1 : 0)
    }
}
