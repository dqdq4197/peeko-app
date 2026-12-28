@testable import PeekoCore
import AppKit

/// 스테이지 매니저의 앱 목록을 피해 카드가 서는지 점검한다.
@MainActor
enum AppStripTest {
    static func run(check: (String, Bool, String) -> Void) {
        let s = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let icon = CGRect(x: -6, y: 450, width: 64, height: 64), app = CGRect(x: 16, y: 470, width: 119, height: 133)
        func wide(_ w: [CGRect], _ r: CGRect) -> CGFloat { AppStrip.measure(w, in: r).width }
        check("앱 목록의 폭 재기", wide([icon, app], s) == AppStrip.usual && wide([icon, CGRect(x: 16, y: 470, width: 180, height: 133)], s) == 196, "")
        check("큰 창과 다른 화면의 창은 빼고 잼", wide([CGRect(x: 0, y: 0, width: 900, height: 700), CGRect(x: 1000, y: 0, width: 180, height: 100), CGRect(x: 1726, y: 400, width: 180, height: 100)], s) == AppStrip.usual
              && wide([CGRect(x: 1726, y: 400, width: 180, height: 100)], s.offsetBy(dx: 1710, dy: 0)) == 196, "")
        let far = CGRect(x: 1710 - 196, y: 470, width: 180, height: 133), r = AppStrip.measure([far], in: s)
        check("앱 목록이 어느 쪽인지", r.corner == .right && r.width == 196 && AppStrip.measure([app], in: s, dockLeft: true).corner == .left
              && AppStrip.measure([], in: s, dockLeft: true).corner == .right && AppStrip.measure([], in: s).corner == .left, "\(r)")
        check("늘 보일 때만 비킴", AppStrip.shows(enabled: true, hides: false) && !AppStrip.shows(enabled: false, hides: false) && !AppStrip.shows(enabled: true, hides: true), "")
        let q = QuickAccess.shared, old = q.strip
        q.strip = { _, _ in 136 }; q.measureSide(); let beside = q.side
        q.strip = { _, _ in 141 }; q.measureSide(); let calm = q.side
        q.strip = { _, _ in 0 }; q.measureSide(); let home = q.side
        q.strip = old
        check("카드가 목록 옆에 서고, 없으면 제자리", beside == 152 && calm == 152 && home == QuickAccess.margin, "\(beside) \(calm) \(home)")

        check("목록이 좁아져도 카드가 오가지 않음", QuickAccess.stays(190, 152) && !QuickAccess.stays(152, 190) && !QuickAccess.stays(190, QuickAccess.margin), "")

        // 구석과 옆 모니터.
        let area = CGRect(x: 0, y: 0, width: 1710, height: 1073), next = s.offsetBy(dx: 1710, dy: 0)
        let l = CardPlace(corner: .left, area: area, side: 40), p = CardPlace(corner: .right, area: area, side: 40)
        check("두 구석의 자리", l.x(220) == 40 && p.x(220) == 1450 && p.x(286) + 286 == 1670 && l.start(220) == -50 && p.start(220) == 1540, "")
        let e = CardPlace.edge(.right, of: s, among: [s, next]), m = CardPlace(corner: .right, area: area, side: 40, edge: e)
        let pushed = m.held(3000, 220), n = CardPlace(corner: .left, area: area, side: 40, edge: 0).held(-1500, 220)
        check("옆 모니터로 넘어가지 않음", e == 1710 && CardPlace.edge(.left, of: s, among: [s, next]) == nil && CardPlace.edge(.left, of: next, among: [s, next]) == 1710
              && pushed + 110 < 1710 && abs(1710 - (pushed + 220) - n) < 0.01 && m.held(1500, 220) == 1500, "\(pushed) \(n)")
        let name = "peeko-corner-\(getpid())".box, d = UserDefaults(suiteName: name)!
        let first = CardCorner.load(d); d.set("right", forKey: Pref.cardCorner); let chosen = CardCorner.load(d); d.set("top", forKey: Pref.cardCorner)
        check("카드 위치 설정", first == .left && chosen == .right && CardCorner.load(d) == .left, "")
        d.removePersistentDomain(forName: name)
    }
}
