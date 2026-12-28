@testable import PeekoCore
import AppKit
import SwiftUI

/// 다른 앱이 peeko:// 주소로 시킨 동작을 동작마다 묻고 기억하는 일.
@MainActor
enum UrlGateTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-url-\(getpid())".box, d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        var ran: [String] = [], filming = false
        func command(_ url: String, _ title: String) -> AppDelegate.Command { .init(title: title, url: url, key: nil, run: { ran.append(url) }) }
        let area = command("capture-area", "영역 캡처"), text = command("capture-text", "텍스트 복사(OCR)"), film = command("record-screen", "전체 화면 녹화")
        func make() -> (UrlBook, UrlGate) { let b = UrlBook(d); return (b, UrlGate(book: b, hidden: true, recording: { filming })) }
        func until(_ ok: () -> Bool) async { for _ in 0..<200 where !ok() { await Moment.pass(16) } }
        /// 막 뜬 창의 클릭은 받지 않으므로 잠시 기다렸다 누른다.
        func press(_ g: UrlGate, _ yes: Bool, keep: Bool = false) async {
            await until { g.panel != nil }; await Moment.pass(600)
            let n = ran.count; g.press(yes, keep: keep); if yes { await until { ran.count > n } } else { await Moment.pass(300) }
        }
        var (book, gate) = make()

        gate.take(area); let title = gate.panel?.title ?? ""; gate.press(true, keep: true)
        check("막 뜬 허용 창의 클릭은 받지 않음", gate.panel != nil && ran.isEmpty && book.allowed.isEmpty, "\(ran)")
        gate.take(area); let one = gate.line.count
        await press(gate, false)
        check("허용하지 않으면 하지 않음", title == "다른 앱에서 영역 캡처를 요청했습니다" && one == 1 && ran.isEmpty && gate.panel == nil && book.allowed.isEmpty, "\(title) \(one) \(ran)")

        gate.take(area); await press(gate, true)
        gate.take(area); let again = gate.panel != nil
        check("이번만 허용하면 다음에 다시 물음", ran == ["capture-area"] && again && book.allowed.isEmpty, "\(ran)")
        await press(gate, true, keep: true); gate.take(area)
        check("묻지 않기를 켜면 바로 함", ran == ["capture-area", "capture-area", "capture-area"] && gate.panel == nil, "\(ran)")
        gate.take(film)
        check("허용한 동작만 열림", gate.panel?.title == "다른 앱에서 전체 화면 녹화를 요청했습니다" && ran.count == 3, gate.panel?.title ?? "없음")

        // 창을 실제로 눌러 본다. 묻지 않기를 켜고 허용한다.
        func click(_ x: CGFloat, _ y: CGFloat) async {
            guard let p = gate.panel else { return }
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0) { p.sendEvent(e) }
                await Moment.pass(60)
            }
        }
        await Moment.pass(600); await click(29, 76); await click(232, 34); await until { ran.count == 4 }
        check("창을 눌러 허용하고 기억시킴", ran.last == "record-screen" && book.allowed == ["capture-area", "record-screen"] && gate.panel == nil, "\(ran) \(book.allowed)")
        book.forget("record-screen"); ran.removeLast()

        // 여럿이 오면 차례로 묻고, 끝없이 쌓이지 않는다. 끄면 묻던 것도 거둔다.
        gate.take(film); for i in 0..<6 { gate.take(command("x\(i)", "동작")) }
        let piled = gate.line.count; await press(gate, false); await until { gate.panel != nil }
        let next = gate.line.first?.key; book.turn(false); gate.take(film); gate.take(area)
        check("차례로 묻고 넷까지만 기다림", piled == 4 && next == "x0", "\(piled) \(next ?? "없음")")
        check("요청 받기를 끄면 묻지 않고 막음", gate.panel == nil && gate.line.isEmpty && ran.count == 3, "\(ran)")
        (book, gate) = make(); let off = !book.on && book.allowed == ["capture-area"]; book.turn(true); book.forget("capture-area"); (book, gate) = make(); gate.take(area)
        check("다시 켜도 기억하고, 거두면 다시 물음", off && book.on && book.allowed.isEmpty && gate.panel != nil, "\(book.allowed)")
        book.turn(false); book.turn(true)

        // 같은 주소가 녹화를 멈추기도 한다. 멈추기만 허용한 것이 녹화를 시작하게 하지 않는다.
        ran = []; filming = true; gate.take(film); let stopping = gate.panel?.title
        await until { gate.panel != nil }; await Moment.pass(600); filming = false; gate.press(true, keep: true); await Moment.pass(500)
        let stale = ran.isEmpty; gate.take(film); let start = gate.panel?.title
        check("녹화 멈추기는 따로 묻고, 그새 끝났으면 하지 않음", stopping == "다른 앱에서 녹화 중지를 요청했습니다" && stale && book.allowed == [UrlBook.stop] && start == "다른 앱에서 전체 화면 녹화를 요청했습니다" && ran.isEmpty, "\(stopping ?? "") \(ran) \(book.allowed)")
        await press(gate, true, keep: true); book.forget(UrlBook.stop); filming = true; gate.take(film)
        check("녹화를 허용했으면 멈추는 것도 바로", ran == ["record-screen", "record-screen"] && gate.panel == nil, "\(ran)")
        filming = false

        // 0.26.0까지 허용해 둔 것은 모든 동작으로 남고, 거두면 예전 값이 되살아나지 않는다.
        d.removePersistentDomain(forName: suite); d.set(true, forKey: Pref.urlAllowed); (book, gate) = make(); ran = []; gate.take(text); gate.take(film)
        let old = book.allowed == [UrlBook.all] && ran.count == 2; book.forget(UrlBook.all); (book, gate) = make(); gate.take(text)
        check("전에 허용한 자동화는 그대로 되고 거둘 수 있음", old && book.allowed.isEmpty && gate.panel != nil && ran.count == 2, "\(ran) \(book.allowed)")
        book.turn(false); book.turn(true)
        let names = ["영역 캡처": "를", "캡처 선반": "을", "텍스트 복사(OCR)": "를", "영역 캡처하고 편집": "을", "이전 영역 다시 캡처": "를"]
        check("동작 이름 뒤의 토씨", names.allSatisfy { UrlGate.Ask.tail($0.key) == $0.value }, "")
        let all = AppDelegate().commands
        check("주소로 부르는 동작마다 아이콘과 토씨가 있음", all.allSatisfy { MenuIcon.names[$0.url] != nil && UrlGate.Ask.tail($0.title) != "을(를)" }, "\(all.filter { MenuIcon.names[$0.url] == nil || UrlGate.Ask.tail($0.title) == "을(를)" }.map(\.url))")

        // 그림: 허용 창과 설정.
        for a in ["capture-area", "record-screen"] { book.allow(a) }
        let long = UrlGate.Ask(key: "", title: "줄바꿈 없이 텍스트 복사", symbol: "text.append") {}, mild = UrlGate.Ask(key: "", title: "전체 화면 녹화", symbol: UrlGate.symbol("record-screen")) {}
        for dark in [false, true] {
            let m = dark ? "dark" : "light"
            for (n, a, keep) in [("url", mild, false), ("url-long", long, true)] {
                let size = await shot(UrlGateView(ask: a, solid: true, keep: keep) { _, _ in }, nil, dark, dir.appendingPathComponent("\(n)-\(m).png"))
                if !dark { check("다른 앱 허용 창 \(n)", size.width == 320 && size.height > 200 && size.height < 290, "\(size)") }
            }
            _ = await shot(GeneralSettings(updating: true, book: book, title: { k in all.first { $0.url == k }?.title }).defaultAppStorage(d).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 540, height: 640), dark, dir.appendingPathComponent("url-settings-\(m).png"))
        }
    }
    private static func shot(_ v: some View, _ size: CGSize?, _ dark: Bool, _ to: URL) async -> CGSize {
        let host = NSHostingView(rootView: v), size = size ?? host.fittingSize
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .clear; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.sizingOptions = []; w.contentView = host; w.orderFrontRegardless(); await Moment.pass(150)
        if let rep = EditorTest.sharp(host) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: to) }
        w.close(); return size
    }
}
