import AppKit
import SwiftUI

/// 도구 막대의 그림. 스포트라이트는 어두운 화면에 밝은 구멍 하나로, 돋보기를 골라 두었으면 돋보기로 그려 결과가 그대로 보이게 한다.
struct ToolIcon: View {
    let tool: Tool
    var lens = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack { picture.transition(.scale(scale: 0.6).combined(with: .opacity)) }.animation(still ? nil : .snappy(duration: 0.22), value: lens)
    }
    @ViewBuilder private var picture: some View {
        if let symbol = lens ? "plus.magnifyingglass" : tool.symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) } else { Hole().fill(style: FillStyle(eoFill: true)).frame(width: 18, height: 14) }
    }
    private struct Hole: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path(roundedRect: r, cornerRadius: 3.5)
            p.addEllipse(in: CGRect(x: r.midX - 4.25, y: r.midY - 4.25, width: 8.5, height: 8.5))
            return p
        }
    }
}
