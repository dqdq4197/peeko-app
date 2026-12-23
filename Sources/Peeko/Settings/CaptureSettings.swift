import SwiftUI

struct CaptureSettings: View {
    @AppStorage(Pref.autoCopy) private var autoCopy = true
    @AppStorage(Pref.loupe) private var loupe = true
    var body: some View {
        Form {
            Section("찍을 때") {
                Toggle("캡처 후 자동으로 복사", isOn: $autoCopy)
                Toggle("영역 선택에 돋보기 표시", isOn: $loupe)
            }
            Section {
                WindowStylePicker()
            } header: { Text("창 캡처") } footer: {
                Text("⇧를 누른 채 창을 찍으면 그때만 바탕화면과 투명 배경을 바꿔 찍습니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }
}
