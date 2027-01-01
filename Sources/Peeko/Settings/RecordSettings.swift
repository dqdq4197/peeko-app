import AppKit
import SwiftUI

struct RecordSettings: View {
    @AppStorage(Pref.systemAudio) private var systemAudio = true
    @AppStorage(Pref.microphone) private var microphone = false
    @AppStorage(Pref.camera) private var camera = false
    @AppStorage(Pref.cameraMirror) private var mirror = true
    @AppStorage(Pref.recordCountdown) private var countdown = 3
    @AppStorage(Pref.recordKeys) private var keys = RecordOptions.Keys.off.rawValue
    @AppStorage(Pref.recordDim) private var dim = true
    @AppStorage(Pref.recordRate) private var rate = Pace.usual
    @AppStorage(Pref.gifRate) private var gifRate = Pace.usualGIF
    @AppStorage(Pref.recordRaw) private var raw = true
    @AppStorage(Pref.recordBar) private var bar = true
    @AppStorage(Pref.recordSound) private var sound = true
    @LocalState private var allowed = KeyAccess.allowed
    @LocalState private var spot = PermitSpot()
    @LocalState private var style = IslandStyle.load(.standard)

    var body: some View {
        Page {
            PageGroup(L("녹화 상태와 알림")) {
                PageRow { IslandStylePicker(style: Binding(get: { style }, set: { style = $0; UserDefaults.standard.set($0.rawValue, forKey: Pref.islandStyle) })) }
                PageSwitch(L("시작과 끝을 소리로 알리기"), note: L("일시정지할 때와 이어서 녹화할 때도 작게 납니다. 이 소리는 영상에 들어가지 않습니다"), isOn: $sound)
                    .onChange(of: sound) { if sound { Cue.start.play() } }
            }
            PageGroup(L("시작‖녹화")) {
                PageSwitch(L("영역을 고른 뒤 설정 막대 보이기"), isOn: $bar)
                PageLine(L("카운트다운")) {
                    Picker("카운트다운", selection: $countdown) {
                        Text("안 함").tag(0)
                        ForEach([3, 5, 10], id: \.self) { Text("\($0)초").tag($0) }
                    }
                }
                PageSwitch(L("녹화 영역 밖을 어둡게"), isOn: $dim)
            }
            PageGroup(L("초당 장수")) {
                let hertz = NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60
                PageLine(L("동영상")) { Picker("동영상", selection: Binding(get: { Pace.fit(rate, hertz) }, set: { rate = $0 })) { ForEach(Pace.choices(hertz), id: \.self) { Text("\($0)장").tag($0) } } }
                PageLine("GIF") { Picker("GIF", selection: $gifRate) { ForEach(Pace.gifs, id: \.self) { Text("\($0)장").tag($0) } } }
            }
            PageGroup(L("소리")) {
                PageSwitch(L("컴퓨터 소리 포함"), isOn: $systemAudio)
                if #available(macOS 15, *) { PageSwitch(L("마이크 포함"), isOn: $microphone) }
            }
            PageGroup(L("내 모습")) {
                PageSwitch(L("카메라로 내 모습 함께 녹화"), isOn: $camera)
                PageSwitch(L("거울처럼 보기"), isOn: $mirror).disabled(!camera)
            }
            PointerSettings()
            PageGroup(L("키 표시")) {
                PageLine(L("누른 키 보여 주기"), note: L("'모든 키'를 고르면 입력한 글자가 영상에 그대로 보입니다. 비밀번호 칸은 대부분 자동으로 빠지지만, 비밀번호를 입력할 때는 녹화를 멈추는 것이 안전합니다")) {
                    Picker("누른 키 보여 주기", selection: $keys) {
                        Text("안 함").tag(RecordOptions.Keys.off.rawValue)
                        Text("단축키만").tag(RecordOptions.Keys.shortcuts.rawValue)
                        Text("모든 키").tag(RecordOptions.Keys.all.rawValue)
                    }
                }
                .background(PermitMark(spot: spot))
                if keys != RecordOptions.Keys.off.rawValue, !allowed {
                    PageLine(L("입력 모니터링 권한이 필요합니다"), note: KeyAccess.hint) { Button("허용…") { KeyAccess.ask(home: { [spot] in spot.rect }) { allowed = KeyAccess.allowed } } }
                }
            }
            PageGroup(L("편집")) {
                PageSwitch(L("녹화한 뒤에도 포인터와 내 모습 바꿀 수 있게"), note: L("동영상을 편집할 때 포인터의 크기와 움직임, 강조, 내 모습의 자리와 모양을 바꿀 수 있게 그것들이 없는 화면도 함께 저장합니다. 저장 공간을 두 배쯤 쓰고, 넓은 화면에서는 녹화가 조금 덜 매끄러울 수 있습니다"), isOn: $raw)
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in if allowed != KeyAccess.allowed { allowed.toggle() } }
    }
}
