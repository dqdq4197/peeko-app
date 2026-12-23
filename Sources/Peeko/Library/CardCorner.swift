import SwiftUI

/// 캡처 카드가 쌓이는 구석.
enum CardCorner: String, CaseIterable {
    case left, right
    var title: String { self == .left ? "왼쪽 아래" : "오른쪽 아래" }
    /// 화면 바깥을 향하는 가로 방향. 카드는 이쪽에서 나타나고 이쪽으로 치운다.
    var way: CGFloat { self == .left ? -1 : 1 }
    static func load(_ d: UserDefaults) -> CardCorner { d.string(forKey: Pref.cardCorner).flatMap(CardCorner.init) ?? .left }
    static var current: CardCorner { load(.standard) }
}

/// 카드의 가로 자리 계산. 좌표는 화면 좌표이고 x는 카드의 왼쪽 끝.
struct CardPlace {
    var corner: CardCorner
    /// Dock과 메뉴 막대를 뺀 화면.
    var area: CGRect
    /// 구석에서 띄우는 거리.
    var side: CGFloat
    /// 바깥쪽에 이어진 모니터가 있으면 그 경계.
    var edge: CGFloat?

    func x(_ width: CGFloat) -> CGFloat { corner == .left ? area.minX + side : area.maxX - side - width }
    /// 처음 나타날 때의 자리. 옆 모니터가 있으면 조금만 비켜서 시작한다.
    func start(_ width: CGFloat) -> CGFloat { x(width) + corner.way * (edge == nil ? 90 : 30) }
    /// 옆 모니터로 넘어가 보이지 않게, 카드의 절반이 넘게 경계를 지나지 못하게 한다.
    func held(_ x: CGFloat, _ width: CGFloat) -> CGFloat {
        guard let edge else { return x }
        let stop = corner == .left ? edge - width * 0.3 : edge - width * 0.7
        let over = (x - stop) * corner.way
        return over <= 0 ? x : stop + corner.way * width * 0.15 * (1 - exp(-over / 60))
    }
    static func edge(_ corner: CardCorner, of f: CGRect, among screens: [CGRect]) -> CGFloat? {
        let beside = screens.contains { s in
            (corner == .left ? s.maxX <= f.minX + 1 : s.minX >= f.maxX - 1) && s.minY < f.maxY && s.maxY > f.minY
        }
        return beside ? (corner == .left ? f.minX : f.maxX) : nil
    }
}

/// 설정에서 카드 자리를 고르는 작은 화면 그림. 스테이지 매니저의 앱 목록과 Dock도 지금 있는 곳에 그린다.
struct CornerPicker: View {
    @Binding var choice: String
    /// 앱 목록이 보이는 쪽. 없으면 nil.
    var strip: CardCorner?
    var dock = "bottom"

    var body: some View {
        HStack(spacing: 14) {
            ForEach(CardCorner.allCases, id: \.self) { c in
                CornerTile(corner: c, on: c == (CardCorner(rawValue: choice) ?? .left), strip: strip, dock: dock) { choice = c.rawValue }
            }
        }
    }
}

private struct CornerTile: View {
    let corner: CardCorner, on: Bool, strip: CardCorner?, dock: String
    let pick: () -> Void
    @LocalState private var over = false

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                MiniScreen(corner: corner, strip: strip, dock: dock, lit: on || over)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(corner.title).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
                    .transaction { $0.animation = nil }   // 굵기가 바뀌며 글자가 깜빡이지 않게
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.15), value: on)
        .animation(.easeOut(duration: 0.15), value: over)
        .accessibilityLabel("카드 위치 \(corner.title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct MiniScreen: View {
    let corner: CardCorner, strip: CardCorner?, dock: String
    /// 고른 쪽과 마우스를 올린 쪽의 카드는 또렷하게.
    let lit: Bool
    private static let size = CGSize(width: 124, height: 78)

    var body: some View {
        Canvas { g, size in
            func box(_ r: CGRect, _ radius: CGFloat, _ c: Color) { g.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(c)) }
            box(CGRect(x: 0, y: 0, width: size.width, height: 5), 0, .primary.opacity(0.12))
            if dock == "bottom" {
                box(CGRect(x: size.width / 2 - 21, y: size.height - 7, width: 42, height: 5), 2, .primary.opacity(0.22))
            } else {
                box(CGRect(x: dock == "left" ? 2 : size.width - 7, y: size.height / 2 - 16, width: 5, height: 32), 2, .primary.opacity(0.22))
            }
            if let strip {   // 앱 목록
                let x = strip == .left ? 5 : size.width - 5 - 11
                for i in 0..<3 { box(CGRect(x: x, y: 19 + CGFloat(i) * 14, width: 11, height: 9), 2, .primary.opacity(0.3)) }
            }
            let w: CGFloat = 26, h: CGFloat = 16, away: CGFloat = strip == corner ? 21 : dock == corner.rawValue ? 11 : 6
            let x = corner == .left ? away : size.width - away - w
            for i in 0..<2 {
                box(CGRect(x: x, y: size.height - 11 - h - CGFloat(i) * (h + 3), width: w, height: h), 3, .accentColor.opacity((lit ? 1 : 0.45) * (i == 0 ? 1 : 0.6)))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}
