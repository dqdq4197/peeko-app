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
    @LocalState private var style = IslandStyle.load(.standard)

    var body: some View {
        Form {
            Section {
                IslandStylePicker(style: Binding(get: { style }, set: { style = $0; UserDefaults.standard.set($0.rawValue, forKey: Pref.islandStyle) }))
                Toggle("시작과 끝을 소리로 알리기", isOn: $sound)
            } header: { Text("녹화 상태와 알림") } footer: {
                Text("일시정지할 때와 이어서 녹화할 때도 작게 납니다. 이 소리는 영상에 들어가지 않습니다.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: sound) { if sound { Cue.start.play() } }
            Section("시작") {
                Toggle("영역을 고른 뒤 설정 막대 보이기", isOn: $bar)
                Picker("카운트다운", selection: $countdown) {
                    Text("안 함").tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text("\($0)초").tag($0) }
                }
                Toggle("녹화 영역 밖을 어둡게", isOn: $dim)
            }
            Section("초당 장수") {
                let hertz = NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60
                Picker("동영상", selection: Binding(get: { Pace.fit(rate, hertz) }, set: { rate = $0 })) { ForEach(Pace.choices(hertz), id: \.self) { Text("\($0)장").tag($0) } }
                Picker("GIF", selection: $gifRate) { ForEach(Pace.gifs, id: \.self) { Text("\($0)장").tag($0) } }
            }
            Section("소리") {
                Toggle("컴퓨터 소리 포함", isOn: $systemAudio)
                if #available(macOS 15, *) { Toggle("마이크 포함", isOn: $microphone) }
            }
            Section("내 모습") {
                Toggle("카메라로 내 모습 함께 녹화", isOn: $camera)
                Toggle("거울처럼 보기", isOn: $mirror).disabled(!camera)
            }
            PointerSettings()
            Section {
                Toggle("녹화한 뒤에도 포인터와 내 모습 바꿀 수 있게", isOn: $raw)
            } footer: {
                Text("동영상을 편집할 때 포인터의 크기와 움직임, 강조, 내 모습의 자리와 모양을 바꿀 수 있게 그것들이 없는 화면도 함께 저장합니다. 저장 공간을 두 배쯤 쓰고, 넓은 화면에서는 녹화가 조금 덜 매끄러울 수 있습니다.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Picker("누른 키 보여 주기", selection: $keys) {
                    Text("안 함").tag(RecordOptions.Keys.off.rawValue)
                    Text("단축키만").tag(RecordOptions.Keys.shortcuts.rawValue)
                    Text("모든 키").tag(RecordOptions.Keys.all.rawValue)
                }
                if keys != RecordOptions.Keys.off.rawValue, !allowed {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("손쉬운 사용 권한이 필요합니다.")
                            Text(KeyAccess.hint).font(.callout)
                        }.foregroundStyle(.secondary)
                        Spacer()
                        Button("권한 요청…", action: KeyAccess.request)
                    }
                }
            } header: { Text("키 표시") } footer: {
                Text("'모든 키'를 고르면 입력한 글자가 영상에 그대로 보입니다. 비밀번호 칸은 대부분 자동으로 빠지지만, 비밀번호를 입력할 때는 녹화를 멈추는 것이 안전합니다.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in if allowed != KeyAccess.allowed { allowed.toggle() } }
    }
}
