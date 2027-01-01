import SwiftUI

/// 앱 아이콘을 조각으로 그린 것. 눈이 포인터를 따라보고, 감고 뜬다. 자리와 색은 Icon/make-icon.swift와 같다.
struct EyeIcon: View {
    let size: CGFloat
    /// 보는 쪽. 길이는 0에서 1까지이고, 없으면 아이콘처럼 오른쪽 위를 본다.
    var gaze: CGVector?
    var open = true, framed = true
    /// 아이콘 판의 한 변. 아래의 수는 모두 이것을 기준으로 적는다.
    static let side: CGFloat = 824
    static let arm: CGFloat = 118, bend: CGFloat = 78, line: CGFloat = 50
    /// 캡처 모서리의 자리.
    static let frame = CGRect(x: 162, y: 162, width: 500, height: 500)

    var body: some View {
        let u = size / Self.side, ball = 300 * u
        ZStack {
            RoundedRectangle(cornerRadius: 190 * u, style: .circular)
                .fill(LinearGradient(colors: [Color.rgb(0xA974F7), Color.rgb(0x7B78F6), Color.rgb(0x3F8CF7)], startPoint: UnitPoint(x: 0.05, y: 0), endPoint: UnitPoint(x: 0.95, y: 1)))
                .overlay(RoundedRectangle(cornerRadius: 190 * u, style: .circular).fill(RadialGradient(colors: [.white.opacity(0.45), .white.opacity(0)], center: UnitPoint(x: 0.28, y: 0.09), startRadius: 0, endRadius: 560 * u)))
                .shadow(color: Color.rgb(0x27276B).opacity(0.3), radius: 22 * u, y: 14 * u)
            CornerMarks(arm: Self.arm * u, bend: Self.bend * u).stroke(.white, style: StrokeStyle(lineWidth: Self.line * u, lineCap: .round))
                .frame(width: Self.frame.width * u, height: Self.frame.height * u).shadow(color: Color.rgb(0x2C2A7D).opacity(0.28), radius: 7 * u, y: 5 * u).opacity(framed ? 1 : 0)
            ZStack {
                Circle().fill(LinearGradient(colors: [.white, Color.rgb(0xD5DEFF)], startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1)))
                ZStack {
                    Circle().fill(Color.rgb(0x2B2A6B)).frame(width: 150 * u, height: 150 * u)
                    Circle().fill(.white).frame(width: 46 * u, height: 46 * u).offset(x: 33 * u, y: -39 * u)
                }.offset(look(u))
                // 눈꺼풀. 감으면 아래에 눈이 가늘게 남는다.
                Circle().fill(Color.rgb(0x8480F6)).frame(width: 460 * u, height: 460 * u).offset(y: (open ? -400 : -128) * u)
            }
            .frame(width: ball, height: ball).clipShape(Circle()).shadow(color: Color.rgb(0x2C2A7D).opacity(0.38), radius: 17 * u, y: 12 * u)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
    private func look(_ u: CGFloat) -> CGSize {
        guard let g = gaze else { return CGSize(width: 40 * u, height: -38 * u) }
        return CGSize(width: g.dx * 62 * u, height: g.dy * 62 * u)
    }
    /// 아이콘에서 포인터까지의 방향. 가까우면 조금만 움직인다.
    static func gaze(from c: CGPoint, to p: CGPoint) -> CGVector {
        let dx = p.x - c.x, dy = p.y - c.y, d = max(1, hypot(dx, dy)), k = min(1, d / 170) / d
        return CGVector(dx: dx * k, dy: dy * k)
    }
}

/// 영역의 네 모서리.
struct CornerMarks: Shape {
    var arm: CGFloat, bend: CGFloat
    func path(in r: CGRect) -> Path { Path(Self.path(r, arm: arm, bend: bend)) }
    static func path(_ r: CGRect, arm: CGFloat, bend: CGFloat) -> CGPath {
        let p = CGMutablePath()
        for (x, y, sx, sy) in [(r.minX, r.minY, 1, 1), (r.maxX, r.minY, -1, 1), (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            p.move(to: CGPoint(x: x, y: y + sy * arm))
            p.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + sx * bend, y: y), radius: bend)
            p.addLine(to: CGPoint(x: x + sx * arm, y: y))
        }
        return p
    }
}

extension NSColor { static func rgb(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) } }
extension Color { static func rgb(_ hex: Int) -> Color { Color(nsColor: .rgb(hex)) } }
