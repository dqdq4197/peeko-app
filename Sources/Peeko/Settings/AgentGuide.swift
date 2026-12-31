import SwiftUI

/// 연결하는 순서를 짧게 움직이는 그림으로 보여 준다. 그림은 실제 앱의 화면이 아니라 순서만 그린 것이다.
struct AgentGuide: View {
    let kind: AgentKind?
    /// 점검에서 볼 때를 정한다. 없으면 계속 되풀이한다.
    var at: Double?
    @LocalState private var start = Date()
    @Still private var still
    /// 한 순서가 보이는 시간.
    static let beat = 2.4

    private var app: Bool { kind == .cursor || kind == .code }
    private var name: String { kind?.title ?? L("에이전트") }
    var steps: [String] {
        if app { return [L("\(name)가 열립니다"), L("peeko의 설치를 누릅니다"), L("설치가 끝나면 연결됩니다")] }
        if kind == nil { return [L("에이전트의 MCP 설정을 엽니다"), L("⌘V로 붙여 넣고 저장합니다"), L("에이전트를 새로 열면 연결됩니다")] }
        return [L("터미널을 엽니다"), L("⌘V로 붙여 넣고 Return을 누릅니다"), L("\(name)를 새로 열면 연결됩니다")]
    }

    var body: some View {
        if let at { page(at) }
        // 동작 줄이기에서는 마지막 모습만 두고 순서는 글로 읽는다.
        else if still { page(Self.beat * 3 - 0.01, all: true) }
        else { TimelineView(.animation) { c in page(max(0, c.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: Self.beat * 3)) } }
    }
    private func page(_ t: Double, all: Bool = false) -> some View {
        let now = min(2, Int(t / Self.beat))
        return VStack(alignment: .leading, spacing: 12) {
            picture(t).frame(width: 272, height: 140).background(.primary.opacity(0.05), in: .rect(cornerRadius: 8)).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    let on = all || i == now
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                        Text(s).fixedSize(horizontal: false, vertical: true)
                    }.font(.system(size: 12)).opacity(on ? 1 : 0.5)
                }
            }
        }.padding(16).frame(width: 304)
    }

    /// 0에서 1까지 부드럽게.
    private func rise(_ t: Double, _ from: Double, _ long: Double = 0.35) -> Double { let x = min(1, max(0, (t - from) / long)); return 1 - pow(1 - x, 3) }
    private func press(_ t: Double, _ at: Double) -> Double { max(0, 1 - abs(t - at) / 0.16) }

    private func picture(_ t: Double) -> some View {
        let b = Self.beat, open = rise(t, 0.35), put = rise(t, b + 0.75, 0.2), done = rise(t, b * 2 + 0.5)
        return ZStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(.primary.opacity(0.18)).frame(width: 6, height: 6) } }.padding(8)
                Group { if app { install(t) } else { text(put, done) } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 236, height: 86).background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.14)))
            .scaleEffect(0.92 + 0.08 * open).opacity(open).offset(y: -17)
            if !app {
                HStack(spacing: 5) { key("⌘", press(t, b + 0.6)); key("V", press(t, b + 0.6)); if kind != nil { key("return", press(t, b + 1.6)) } }
                    .opacity(rise(t, b + 0.1, 0.2) * (1 - rise(t, b * 2, 0.2))).offset(y: 48)
            }
            HStack(spacing: 6) { Circle().fill(.green).frame(width: 7, height: 7); Text("연결됨").font(.system(size: 12, weight: .medium)) }
                .padding(.horizontal, 11).frame(height: 26).background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.14)))
                .scaleEffect(0.9 + 0.1 * done).opacity(done).offset(y: 48)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func text(_ put: Double, _ done: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if kind == nil {
                Text("\"mcpServers\": {\n  \"peeko\": …\n}").opacity(put)
            } else {
                HStack(spacing: 5) { Text("%").foregroundStyle(.secondary); Text("\(kind!.rawValue) mcp add … peeko").opacity(put) }
                HStack(spacing: 5) { Text("%").foregroundStyle(.secondary); Text(kind!.rawValue) }.opacity(done)
            }
        }.font(.system(size: 11, design: .monospaced)).padding(.horizontal, 10).padding(.top, 1)
    }
    private func install(_ t: Double) -> some View {
        let b = Self.beat, down = press(t, b + 1), did = t > b + 1.1
        return HStack {
            VStack(alignment: .leading, spacing: 2) { Text("peeko").font(.system(size: 12, weight: .medium)); Text("MCP").font(.system(size: 10)).foregroundStyle(.secondary) }
            Spacer()
            Text(did ? "설치됨" : "설치").font(.system(size: 11)).foregroundStyle(did ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white)).padding(.horizontal, 10).frame(height: 20)
                .background(did ? AnyShapeStyle(.primary.opacity(0.07)) : AnyShapeStyle(Color.accentColor), in: .rect(cornerRadius: 5)).scaleEffect(1 - 0.06 * down)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "cursorarrow").font(.system(size: 15)).offset(x: 6 + 40 * (1 - rise(t, b + 0.2, 0.6)), y: 11 + 26 * (1 - rise(t, b + 0.2, 0.6))).opacity(rise(t, b + 0.1, 0.2) * (1 - rise(t, b * 2, 0.2)))
                }
        }.padding(.horizontal, 14).padding(.top, 8)
    }
    private func key(_ s: String, _ down: Double) -> some View {
        Text(s).font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).frame(minWidth: 24, minHeight: 22)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.3 * down)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.2))).scaleEffect(1 - 0.08 * down)
    }
}
