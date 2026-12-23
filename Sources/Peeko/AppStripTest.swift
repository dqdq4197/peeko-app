import AppKit

/// 스테이지 매니저의 앱 목록을 피해 카드가 서는지 점검한다.
@MainActor
enum AppStripTest {
    static func run(check: (String, Bool, String) -> Void) {
        let s = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let icon = CGRect(x: -6, y: 450, width: 64, height: 64), app = CGRect(x: 16, y: 470, width: 119, height: 133)
        check("앱 목록의 폭 재기", AppStrip.measure([icon, app], in: s) == AppStrip.usual && AppStrip.measure([icon, CGRect(x: 16, y: 470, width: 180, height: 133)], in: s) == 196, "")
        check("큰 창과 다른 화면의 창은 빼고 잼", AppStrip.measure([CGRect(x: 0, y: 0, width: 900, height: 700), CGRect(x: 1400, y: 0, width: 180, height: 100), CGRect(x: 1726, y: 400, width: 180, height: 100)], in: s) == AppStrip.usual
              && AppStrip.measure([CGRect(x: 1726, y: 400, width: 180, height: 100)], in: s.offsetBy(dx: 1710, dy: 0)) == 196, "")
        check("왼쪽에 늘 보일 때만 비킴", AppStrip.shows(enabled: true, hides: false, dockLeft: false) && !AppStrip.shows(enabled: false, hides: false, dockLeft: false)
              && !AppStrip.shows(enabled: true, hides: true, dockLeft: false) && !AppStrip.shows(enabled: true, hides: false, dockLeft: true), "")
        let q = QuickAccess.shared, old = q.strip
        q.strip = { _ in 136 }; q.measureSide(); let beside = q.side
        q.strip = { _ in 141 }; q.measureSide(); let calm = q.side
        q.strip = { _ in 0 }; q.measureSide(); let home = q.side
        q.strip = old
        check("카드가 목록 옆에 서고, 없으면 제자리", beside == 152 && calm == 152 && home == QuickAccess.margin, "\(beside) \(calm) \(home)")
    }
}
