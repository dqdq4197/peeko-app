import AppKit
import SwiftUI

/// 다른 앱이 peeko:// 주소로 시킨 동작 가운데 묻지 않고 해도 되는 것을 기억한다.
@MainActor
final class UrlBook: ObservableObject {
    /// 점검에서는 사용자의 설정을 읽지 않게 바꿔 둔다.
    static var shared = UrlBook()
    /// 0.26.0까지는 한 번 허용하면 모든 동작이 열렸다. 그때 허용한 것은 쓰던 자동화가 멈추지 않게 이 이름으로 남긴다.
    static let all = "*"
    /// 녹화 중에 같은 주소가 오면 녹화를 멈춘다. 멈추기만 허용한 것이 녹화를 시작하게 하지는 않는다.
    static let stop = "record-stop"
    private let defaults: UserDefaults
    /// 요청을 받는지. 끄면 묻지 않고 막는다.
    @Published private(set) var on: Bool
    /// 묻지 않고 하는 동작. 허용한 차례대로다.
    @Published private(set) var allowed: [String]
    var closed: () -> Void = {}

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        on = defaults.object(forKey: Pref.urlOn) as? Bool ?? true
        allowed = defaults.stringArray(forKey: Pref.urlActions) ?? (defaults.bool(forKey: Pref.urlAllowed) ? [Self.all] : [])
    }
    func allows(_ key: String) -> Bool { allowed.contains(Self.all) || allowed.contains(key) || key == Self.stop && allowed.contains { $0.hasPrefix("record-") } }
    func allow(_ key: String) { if !allowed.contains(key) { allowed.append(key); save() } }
    func forget(_ key: String) { allowed.removeAll { $0 == key }; save() }
    func turn(_ on: Bool) {
        self.on = on; defaults.set(on, forKey: Pref.urlOn)
        if !on { closed() }
    }
    private func save() { defaults.set(allowed, forKey: Pref.urlActions) }
}

/// 처음 보는 동작이면 할지 묻는다. 어느 앱이 시켰는지는 주소만으로 믿을 만하게 알 수 없어 적지 않는다.
@MainActor
final class UrlGate {
    static let shared = UrlGate(book: .shared)
    /// drop은 하지 않기로 했을 때 부른다. 기다리는 단축어에 알려 준다.
    struct Ask { let key: String, title: String, symbol: String, run: () -> Void; var drop: () -> Void = {} }
    private let book: UrlBook, hidden: Bool, recording: @MainActor () -> Bool
    private(set) var line: [Ask] = []
    private(set) var panel: KeyPanel?
    private var shown = 0.0

    /// hidden이면 창을 화면 밖에 둔다. 점검에서 쓴다.
    init(book: UrlBook, hidden: Bool = false, recording: @escaping @MainActor () -> Bool = { Recorder.current != nil }) {
        self.book = book; self.hidden = hidden; self.recording = recording
        book.closed = { [weak self] in self?.clear() }
    }

    /// 해도 되는지만 묻는다. 단축어처럼 답을 기다렸다가 스스로 하는 쪽에서 쓴다.
    func ask(_ c: AppDelegate.Command) async -> Bool {
        await withCheckedContinuation { k in take(.init(title: c.title, url: c.url, key: nil, run: { k.resume(returning: true) })) { k.resume(returning: false) } }
    }
    func take(_ c: AppDelegate.Command, drop: @escaping () -> Void = {}) {
        guard book.on else { drop(); return }
        let films = c.url.hasPrefix("record-"), stops = films && recording()
        // 묻는 사이에 녹화가 시작되거나 끝났으면 허용한 일과 달라지므로 하지 않는다.
        let run = { [recording] in if !films || recording() == stops { c.run() } else { drop() } }
        let ask = stops ? Ask(key: UrlBook.stop, title: L("녹화 중지"), symbol: MenuIcon.names["stop"]!, run: run, drop: drop)
            : Ask(key: c.url, title: c.title, symbol: Self.symbol(c.url), run: run, drop: drop)
        if book.allows(ask.key) { run(); return }
        // 같은 것을 거듭 시켜도 창은 하나고, 끝없이 쌓이지 않는다.
        guard !line.contains(where: { $0.key == ask.key }), line.count < 4 else { drop(); return }
        line.append(ask)
        if line.count == 1 { present() }
    }
    /// 메뉴의 아이콘을 쓰되, 작은 동그라미 안에서 뭉개지는 것은 단순한 것으로 바꾼다.
    static func symbol(_ url: String) -> String { url == "capture-area" ? "camera.viewfinder" : url.hasPrefix("record-") ? "record.circle" : MenuIcon.names[url] ?? "camera.viewfinder" }
    /// 창의 단추를 눌렀다. 창이 찍히지 않도록 사라진 다음에 일을 시작한다.
    func press(_ yes: Bool, keep: Bool) {
        guard let a = line.first, let p = panel, Moment.now - shown >= AgentGate.calm else { return }
        line.removeFirst(); panel = nil
        if yes, keep { book.allow(a.key) }
        GateLook.hide(p) { [weak self] in
            if yes { a.run() } else { a.drop() }
            // 다음 것을 묻는 창이 방금 허용한 캡처에 찍히지 않게 한다.
            Moment.after(yes ? 0.6 : 0) { self?.present() }
        }
    }
    private func clear() { let left = line; line = []; panel?.close(); panel = nil; left.forEach { $0.drop() } }
    private func present() {
        // 기다리는 사이에 설정에서 허용한 것은 다시 묻지 않는다. 시킨 지 지난 일이니 하지도 않는다.
        let late = line.filter { book.allows($0.key) }
        line.removeAll { book.allows($0.key) }; late.forEach { $0.drop() }
        guard panel == nil, let a = line.first else { return }
        panel = GateLook.show(UrlGateView(ask: a) { [weak self] in self?.press($0, keep: $1) }, title: a.ask, hidden: hidden, aside: AgentGate.shared.panel != nil)
        shown = Moment.now
    }
}

extension UrlGate.Ask {
    var ask: String { L("다른 앱에서 \(title)\(Self.tail(title)) 요청했습니다") }
    /// 괄호 안은 읽지 않는다: 텍스트 복사(OCR)를.
    static func tail(_ s: String) -> String {
        let read = s.replacingOccurrences(of: #"\([^)]*\)$"#, with: "", options: .regularExpression)
        guard let u = read.unicodeScalars.last?.value, (0xAC00...0xD7A3).contains(u) else { return "을(를)" }   // 옮기지 않음: 한국어 문장에만 붙는 토씨
        return (u - 0xAC00) % 28 == 0 ? "를" : "을"   // 옮기지 않음: 토씨
    }
}

/// 에이전트를 허용할 때와 같은 모양이다. Peeko 아이콘에 시킨 동작을 작게 얹는다.
struct UrlGateView: View {
    let ask: UrlGate.Ask
    /// 뒤가 비치지 않게 그린다. 그림으로 떠서 볼 때 쓴다.
    var solid = false
    @LocalState var keep = false
    let answer: (Bool, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: ask.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 25, height: 25)
                        .background(Color(white: 0.22), in: .circle).overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)).offset(x: 5, y: 3)
                }.padding(.leading, -3).accessibilityHidden(true)
            Text(ask.ask).font(.system(size: 15, weight: .bold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            Text("직접 시킨 일이 아니라면 허용하지 마세요.").font(.system(size: 12.5)).foregroundStyle(GateLook.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Toggle("다음부터 이 동작은 묻지 않기", isOn: $keep).toggleStyle(.checkbox).font(.system(size: 13)).padding(.top, 16)
            HStack(spacing: 8) {
                Button("허용 안 함") { answer(false, false) }.buttonStyle(GateChoice(main: false)).keyboardShortcut(.cancelAction)
                Button("허용") { answer(true, keep) }.buttonStyle(GateChoice(main: true))
            }.padding(.top, 18)
        }.modifier(GateLook.Frame(title: ask.ask, solid: solid))
    }
}
