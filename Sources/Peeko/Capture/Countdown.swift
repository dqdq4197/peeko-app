import AppKit
import SwiftUI

/// 타이머 숫자. Esc를 누르거나, 숫자를 클릭하거나, 단축키를 다시 누르면 취소한다.
@MainActor
enum Countdown {
    private static var task: Task<Bool, Never>?
    static func cancel() -> Bool {
        guard let task else { return false }
        task.cancel()
        return true
    }
    /// marks를 주면 끝난 뒤에도 남겨 두어 이어지는 녹화가 그대로 쓴다.
    static func run(_ seconds: Int, over rect: CGRect, marks given: AreaMarks? = nil) async -> Bool {
        let t = Task { @MainActor in
            let marks = given ?? AreaMarks(rect)
            let model = CountdownModel()
            model.escape = HotKeys.shared.holdEscape { _ = cancel() }
            let host = FirstMouseHost(rootView: CountdownBadge(model: model) { task?.cancel() })
            let p = KeyPanel.overlay(frame: CGRect(x: rect.midX - 60, y: rect.midY - 80, width: 120, height: 128), level: .statusBar)
            p.contentView = host
            p.orderFrontRegardless()
            defer { HotKeys.shared.releaseEscape(); if given == nil { marks.close() }; p.close() }
            for n in stride(from: seconds, to: 0, by: -1) {
                model.left = n
                do { try await Task.sleep(for: .seconds(1)) } catch { return false }
            }
            return true
        }
        task = t
        defer { task = nil }
        return await t.value
    }
}
@MainActor private final class CountdownModel: ObservableObject { @Published var left = 0; var escape = false }

private struct CountdownBadge: View {
    @ObservedObject var model: CountdownModel
    let cancel: () -> Void
    var body: some View {
        Button(action: cancel) {
            VStack(spacing: 8) {
                Text("\(model.left)").font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true)).animation(.snappy, value: model.left)
                    .foregroundStyle(.white).frame(width: 96, height: 96).background(.black.opacity(0.7), in: Circle())
                if model.escape {
                    Text("Esc 취소").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 9).frame(height: 22).background(.black.opacity(0.7), in: Capsule())
                }
            }.frame(maxHeight: .infinity, alignment: .top)
        }.buttonStyle(.plain).accessibilityLabel("\(model.left)초 남음, 누르면 취소")
    }
}
