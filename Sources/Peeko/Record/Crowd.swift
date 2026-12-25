import SwiftUI

/// 칸이 너무 많아 하나하나 알아볼 수 없을 때, 좁은 칸은 한 장으로 그린다. 긴 영상에서는 칸이 수천 개여서 저마다 화면을 만들면 창이 멈춘다.
/// 시간 줄을 늘리면 칸이 넓어지고 보이는 수가 줄어 다시 하나하나 보인다.
@MainActor
enum Crowd {
    /// 이보다 많을 때만 좁은 칸을 합친다.
    static let most = 80
    static let least: CGFloat = 8
    struct Seat<T: Identifiable>: Identifiable { let item: T, x: CGFloat, w: CGFloat; var faint = false; var id: T.ID { item.id } }
    /// keep은 고르거나 가리키고 있어 좁아도 따로 보여야 하는 칸.
    static func split<T>(_ all: [Seat<T>], keep: (T) -> Bool) -> (seats: [Seat<T>], bars: [MovieModel.Bar]) {
        guard all.count > most else { return (all, []) }
        var seats: [Seat<T>] = [], bars: [MovieModel.Bar] = []
        for s in all { if s.w >= least || keep(s.item) { seats.append(s) } else { bars.append(.init(x: s.x, w: s.w, faint: s.faint)) } }
        return (seats, join(bars))
    }
    /// 화면의 한 점 안에 겹친 칸을 하나로 잇는다. 그래서 칸이 몇 개든 줄의 너비보다 많아지지 않는다.
    static func join(_ all: [MovieModel.Bar]) -> [MovieModel.Bar] {
        guard all.count > most else { return all }
        return all.reduce(into: []) { out, b in
            if let l = out.last, l.faint == b.faint, b.x - (l.x + l.w) < 1 { out[out.count - 1].w = max(l.w, b.x + b.w - l.x) } else { out.append(b) }
        }
    }
}

struct CrowdBars: View {
    let all: [MovieModel.Bar], color: Color, name: String
    var body: some View {
        if !all.isEmpty {
            ZStack { Lines(all: all.filter { !$0.faint }).fill(color); Lines(all: all.filter(\.faint)).fill(color.opacity(0.35)) }
                .allowsHitTesting(false).accessibilityElement().accessibilityLabel("\(name) 여러 개. 시간 줄을 늘리면 하나씩 보입니다")
        }
    }
    private struct Lines: Shape {
        let all: [MovieModel.Bar]
        func path(in r: CGRect) -> Path { Path { p in for b in all { p.addRect(CGRect(x: b.x, y: r.minY, width: max(1.5, b.w), height: r.height)) } } }
    }
}

/// 클릭한 때의 점들.
struct Dots: Shape {
    let at: [CGFloat], size: CGFloat
    /// 거의 같은 자리의 점은 하나만 둔다.
    static func spread(_ all: some Sequence<CGFloat>) -> [CGFloat] { all.reduce(into: []) { if let l = $0.last, abs($1 - l) < 1 { return }; $0.append($1) } }
    func path(in r: CGRect) -> Path { Path { p in for x in at { p.addEllipse(in: CGRect(x: x - size / 2, y: r.midY - size / 2, width: size, height: size)) } } }
}
