import CoreGraphics

/// 점선. 길이에 맞춰 간격을 조금씩 고르게 바꿔서, 양 끝과 모서리가 늘 선으로 끝난다.
enum Dash {
    /// 둥근 끝을 뺀 토막과 사이의 길이. 눈에는 굵기의 2.6배쯤 긋고 1.6배쯤 비워 보인다.
    static let on: CGFloat = 1.6, off: CGFloat = 2.6

    /// 열린 선. 양 끝에서 온전한 토막으로 시작하고 끝난다.
    static func open(_ path: CGPath, length: CGFloat, width: CGFloat) -> CGPath {
        let on = on * width, off = off * width, n = ((length - on) / (on + off)).rounded()
        guard n >= 1 else { return path }
        let k = length / (n * (on + off) + on)
        return path.copy(dashingWithPhase: 0, lengths: [on * k, off * k])
    }
    /// 네 변을 따로 나눈다. 모서리마다 두 변의 반 토막이 만나 꺾인 선이 된다.
    static func rect(_ r: CGRect, width: CGFloat) -> CGPath {
        let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)], out = CGMutablePath()
        for i in 0..<4 {
            let a = c[i], b = c[(i + 1) % 4], side = CGMutablePath()
            side.move(to: a); side.addLine(to: b)
            out.addPath(round(side, length: hypot(b.x - a.x, b.y - a.y), width: width, phase: 0.5))
        }
        return out
    }
    static func round(_ r: CGRect, corner c: CGFloat, width: CGFloat) -> CGPath {
        round(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil), length: 2 * (r.width + r.height) - (8 - 2 * .pi) * c, width: width, phase: 0.5, by: 4)
    }
    static func ellipse(_ r: CGRect, width: CGFloat) -> CGPath {
        let a = r.width / 2, b = r.height / 2, h = a + b > 0 ? (a - b) * (a - b) / ((a + b) * (a + b)) : 0
        let length = .pi * (a + b) * (1 + 3 * h / (10 + (4 - 3 * h).squareRoot()))
        return round(CGPath(ellipseIn: r, transform: nil), length: length, width: width, phase: 0.5, by: 4)
    }
    /// 토막과 사이가 빈틈없이 되풀이되는 선. phase는 토막의 어디에서 시작하는지. 토막의 수를 step의 배수로 하면 돌리고 뒤집어도 같은 모양이다.
    private static func round(_ path: CGPath, length: CGFloat, width: CGFloat, phase: CGFloat, by step: CGFloat = 1) -> CGPath {
        let on = on * width, off = off * width, n = (length / (on + off) / step).rounded() * step
        guard n >= 1 else { return path }
        let k = length / (n * (on + off))
        return path.copy(dashingWithPhase: on * k * phase, lengths: [on * k, off * k])
    }
}

extension Mark {
    /// 화살촉에 가릴 만큼 잘라 낸 선의 a에서 b까지. 점선이면 토막 낸다.
    func strokes(_ a: CGFloat = 0, _ b: CGFloat = 1) -> CGPath {
        let path = shaft(a, b)
        guard isDashed else { return path }
        let n = isCurved ? 32 : 1
        var length: CGFloat = 0, last = along(a)
        for i in 1...n { let p = along(a + (b - a) * CGFloat(i) / CGFloat(n)); length += hypot(p.x - last.x, p.y - last.y); last = p }
        return Dash.open(path, length: length, width: width)
    }
}
