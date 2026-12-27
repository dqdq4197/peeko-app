import AppKit
import SwiftUI

/// Peeko를 밖에서 쓰게 하는 것들.
struct AutoSettings: View {
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @AppStorage(Pref.agent) private var agent = false
    @LocalState private var copied = false

    var body: some View {
        Page {
            PageGroup("AI 에이전트", note: "Claude 같은 에이전트가 창을 찍거나 녹화하고, 열린 편집기에서 함께 고칩니다.") {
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
            PageGroup("다른 앱") {
                PageSwitch("다른 앱에서 바로 캡처 시작", note: "단축어나 Raycast에서 peeko:// 주소로 찍고 녹화합니다. 끄면 먼저 묻습니다", isOn: $urlAllowed)
            }
        }
        .onChange(of: agent) { Agent.sync() }
    }
}
