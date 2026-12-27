import AppKit
import SwiftUI

struct CardSettings: View {
    @AppStorage(Pref.cardCorner) private var corner = CardCorner.left.rawValue
    @AppStorage(Pref.cardSize) private var size = "normal"
    @LocalState private var strip: CardCorner?
    @LocalState private var dock = "bottom"
    @AppStorage(Pref.cardSeconds) private var seconds = 0.0
    @AppStorage(Pref.cardFollows) private var follows = true
    @AppStorage(Pref.cardSaves) private var saves = false

    var body: some View {
        Form {
            Section {
                LabeledContent("카드 위치") { CornerPicker(choice: $corner, strip: strip, dock: dock) }
            } footer: { note("카드는 화면 바깥쪽으로 밀면 닫힙니다. 스테이지 매니저의 앱 목록이 있으면 가리지 않게 비켜 섭니다.") }
            Section {
                Picker("카드 크기", selection: $size) {
                    Text("작게").tag("small"); Text("보통").tag("normal"); Text("크게").tag("large")
                }.pickerStyle(.segmented)
            } footer: { note("다음에 나오는 카드부터 적용됩니다.") }
            Section {
                Toggle("쓰고 있는 모니터로 카드 옮기기", isOn: $follows)
            } footer: { note("다른 모니터의 창을 쓰기 시작하면 카드도 따라갑니다. 카드에 마우스를 올려 둔 동안에는 옮기지 않습니다.") }
            Section {
                Picker("자동으로 닫기", selection: $seconds) {
                    Text("안 함").tag(0.0)
                    ForEach([5.0, 10, 30, 60], id: \.self) { Text("\(Int($0))초 뒤").tag($0) }
                }
                // 보관함 폴더를 골랐으면 이미 거기에 있다.
                if !Vault.isSet { Toggle("닫기 전에 데스크탑에 저장", isOn: $saves).disabled(seconds == 0) }
            } footer: { note("카드에 마우스를 올리거나 카드를 숨겨 두면 시간이 멈춥니다. 닫힌 카드는 캡처 기록에 남고, '마지막 카드 다시 보기'로 꺼낼 수 있습니다.") }
        }
        .formStyle(.grouped)
        .onChange(of: seconds) { QuickAccess.shared.updateTimers() }
        .onChange(of: corner) { QuickAccess.shared.cornerChanged() }
        .onAppear(perform: look)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in look() }
    }
    /// 스테이지 매니저나 Dock을 바꾸면 그림도 따라간다.
    private func look() {
        let s = NSScreen.main.flatMap { AppStrip.strip(on: $0)?.corner }, d = AppStrip.dock
        if s != strip { strip = s }
        if d != dock { dock = d }
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}
