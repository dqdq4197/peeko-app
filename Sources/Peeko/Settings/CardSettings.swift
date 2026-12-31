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
        Page {
            PageGroup(L("보이는 곳")) {
                PageLine(L("위치"), note: L("스테이지 매니저의 앱 목록은 가리지 않습니다")) { CornerPicker(choice: $corner, strip: strip, dock: dock) }
                PageLine(L("크기"), note: L("다음에 나오는 카드부터 적용됩니다")) {
                    Picker("카드 크기", selection: $size) { Text("작게").tag("small"); Text("보통").tag("normal"); Text("크게").tag("large") }.pickerStyle(.segmented)
                }
                PageSwitch(L("쓰는 모니터로 따라가기"), note: L("카드에 마우스를 올려 둔 동안에는 옮기지 않습니다"), isOn: $follows)
            }
            PageGroup(L("닫기")) {
                PageLine(L("자동으로 닫기"), note: L("마우스를 올리거나 카드를 숨겨 두면 시간이 멈춥니다. 닫힌 카드는 캡처 기록에 남습니다")) {
                    Picker("자동으로 닫기", selection: $seconds) {
                        Text("안 함").tag(0.0)
                        ForEach([5.0, 10, 30, 60], id: \.self) { Text("\(Int($0))초 뒤").tag($0) }
                    }
                }
                // 보관함 폴더를 골랐으면 이미 거기에 있다.
                if !Vault.isSet { PageSwitch(L("닫기 전에 데스크탑에 저장"), isOn: $saves).disabled(seconds == 0) }
            }
        }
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
}
