import SwiftUI

struct CaptureSettings: View {
    @AppStorage(Pref.autoCopy) private var autoCopy = true
    @AppStorage(Pref.loupe) private var loupe = true
    @AppStorage(Pref.capturePointer) private var pointer = false
    @AppStorage(Pref.captureCue) private var cue = Cue.tick.rawValue
    var body: some View {
        Page {
            PageGroup(L("찍을 때")) {
                PageSwitch(L("캡처 후 자동으로 복사"), isOn: $autoCopy)
                PageSwitch(L("영역 선택에 돋보기 표시"), isOn: $loupe)
                PageLine(L("소리")) {
                    Picker("소리", selection: $cue) {
                        ForEach(Cue.shots) { Text($0.name).tag($0.rawValue) }
                        Divider()
                        Text("없음").tag(Cue.none)
                    }
                    .onChange(of: cue) { Cue.shot?.play() }   // 고르면 바로 들려준다
                }
                PageSwitch(L("포인터도 함께 찍기"), note: L("단축키를 누른 순간의 포인터를 담습니다. 편집기에서 옮기거나, 키우거나, 지울 수 있습니다"), isOn: $pointer)
            }
            PageGroup(L("창 캡처"), note: L("⇧를 누른 채 창을 찍으면 그때만 바탕화면과 투명 배경을 바꿔 찍습니다")) { WindowStylePicker() }
        }
    }
}
