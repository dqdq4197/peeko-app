import AppKit
import SwiftUI

/// Claude 같은 AI 에이전트가 Peeko를 쓰게 하는 설정.
struct AgentSettings: View {
    @AppStorage(Pref.agent) private var agent = false
    @LocalState private var copied = false

    var body: some View {
        Page {
            PageGroup("연결", note: "Claude 같은 에이전트가 창을 찍거나 녹화하고, 열린 편집기에서 함께 고칩니다.") {
                PageSwitch("AI 에이전트가 Peeko를 쓰도록 허용", note: "찍을 때마다 화면에 알리고, 고친 것은 ⌘Z로 되돌립니다. 마이크와 카메라는 쓰지 않습니다. 에이전트가 본 화면은 그 AI 서비스로 전해집니다", isOn: $agent)
                if agent {
                    PageLine("Claude Code에 연결", note: "복사한 명령을 터미널에 붙여 넣습니다") {
                        Button(copied ? "복사했습니다" : "명령 복사") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Agent.command, forType: .string); copied = true
                            Task { try? await Moment.wait(1.6); copied = false }
                        }.help(Agent.command)
                    }
                }
            }
        }
        .onChange(of: agent) { Agent.sync() }
    }
}
