import AppKit
import SwiftUI

/// Peeko를 밖에서 쓰게 하는 것들.
struct AutoSettings: View {
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @AppStorage(Pref.agent) private var agent = false
    @LocalState private var copied = false

    var body: some View {
        Form {
            Section {
                Toggle("AI 에이전트가 Peeko를 쓰도록 허용", isOn: $agent)
                if agent {
                    LabeledContent("Claude Code에 연결") {
                        Button(copied ? "복사했습니다" : "명령 복사") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Agent.command, forType: .string); copied = true
                            Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                        }.help(Agent.command)
                    }
                }
            } header: { Text("에이전트") } footer: {
                Text("Claude 같은 에이전트가 창을 찍거나 녹화하고, 열린 편집기에서 이미지와 영상을 함께 고칠 수 있습니다. 찍을 때마다 화면에 알리고, 고친 것은 ⌘Z로 되돌립니다. 마이크와 카메라는 쓰지 않습니다. 에이전트가 본 화면은 그 AI 서비스로 전해집니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("다른 앱에서 바로 캡처 시작", isOn: $urlAllowed)
            } header: { Text("다른 앱") } footer: {
                Text("단축어나 Raycast 같은 앱이 peeko://capture-area 같은 주소로 캡처와 녹화를 시작할 수 있습니다. 끄면 시작하기 전에 먼저 묻습니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onChange(of: agent) { Agent.sync() }
    }
}
