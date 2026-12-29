@testable import PeekoCore
import SwiftUI

/// 점검이 쓰는 설정이 macOS의 설정처럼 움직이는지. 모든 점검이 이 위에서 돈다.
@MainActor
enum StoreTest {
    private struct Shown: View {
        @AppStorage("n") var n = 7
        let seen: (Int) -> Void
        var body: some View { let _ = seen(n); Text("\(n)") }
    }
    static func run(check: (String, Bool, String) -> Void) async {
        let name = "store-\(getpid())", d = UserDefaults.box(name), other = UserDefaults.box(name + "-b"); defer { d.removePersistentDomain(forName: name) }
        d.set(true, forKey: "b"); d.set(3, forKey: "i"); d.set(2.5, forKey: "f"); d.set("12", forKey: "s"); d.set([1, 2], forKey: "a"); d.set(["x": "y"], forKey: "d"); d.set(Data([1]), forKey: "z")
        check("쓴 대로 읽음", d.bool(forKey: "b") && d.integer(forKey: "i") == 3 && d.double(forKey: "f") == 2.5 && d.string(forKey: "s") == "12" && d.array(forKey: "a") as? [Int] == [1, 2] && d.dictionary(forKey: "d") as? [String: String] == ["x": "y"] && d.data(forKey: "z") == Data([1]), "")
        check("글자와 숫자를 바꿔 읽음", d.integer(forKey: "s") == 12 && d.string(forKey: "i") == "3" && d.object(forKey: "b") as? Bool == true && d.object(forKey: "i") as? Double == 3, "")
        check("다시 열어도 있고 다른 것과 섞이지 않음", UserDefaults.box(name).integer(forKey: "i") == 3 && other.object(forKey: "i") == nil && UserDefaults.standard.object(forKey: "z") == nil, "")
        d.removeObject(forKey: "i"); d.set(nil as Any?, forKey: "s")
        check("지우면 없음", d.object(forKey: "i") == nil && d.integer(forKey: "i") == 0 && d.string(forKey: "s") == nil, "")
        // 설정 화면이 바깥에서 바뀐 값을 바로 보는지
        var seen: [Int] = []; let host = NSHostingView(rootView: Shown { seen.append($0) }.defaultAppStorage(d)); host.frame = CGRect(x: 0, y: 0, width: 50, height: 20)
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 50, height: 20), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = host; w.orderFrontRegardless(); defer { w.close() }
        host.layoutSubtreeIfNeeded(); await Moment.pass(100); d.set(9, forKey: "n"); await SelfTest.until(2000) { seen.last == 9 }
        check("화면이 바뀐 값을 따라감", seen.first == 7 && seen.last == 9, "\(seen)")
        d.removePersistentDomain(forName: name); check("모두 지움", d.dictionaryRepresentation().isEmpty, "")
    }
}
