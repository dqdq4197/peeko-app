import AppKit
import SwiftUI

/// 처음 보는 프로그램이 실제 일을 시키면 사용자에게 한 번 묻고, 그 답을 기억한다.
@MainActor
final class AgentGate {
    static let shared = AgentGate(book: .shared)
    struct Ask: Equatable { let who: AgentCaller, said: String, work: String }
    private enum Answer { case yes, no, later }
    /// 에이전트마다 정해 둔 시간을 넘겨 기다리면 실패로 여기므로, 그 전에 아직이라고 알린다. 창은 답할 때까지 둔다.
    private let patience: Double
    /// 창이 막 떴을 때의 클릭은 다른 것을 누르려던 것이다.
    static let calm = 0.5
    private let book: AgentBook
    private(set) var line: [Ask] = []
    private var waiting: [String: [Int: CheckedContinuation<Answer, Never>]] = [:], count = 0
    private(set) var panel: KeyPanel?
    private var shown = 0.0
    private let hidden: Bool

    /// hidden이면 창을 화면 밖에 둔다. 점검에서 쓴다.
    init(book: AgentBook, patience: Double = 45, hidden: Bool = false) {
        self.book = book; self.patience = patience; self.hidden = hidden
        book.decided = { [weak self] in self?.settle($0, $1 ? .yes : .no) }
    }

    /// 해도 되면 nil, 아니면 에이전트에게 돌려줄 말.
    func check(_ tool: String, _ args: [String: Any], _ from: String?, _ who: AgentCaller) async -> AgentReply? {
        let said = from ?? "", place = L("설정 › \(SettingsPane.agent.title)")
        book.met(said, used: false, who: who)
        var answer: Answer
        switch book.allowed(who) {
        case true?: answer = .yes
        case false?: answer = .no
        case nil:
            // 이름을 바꿔 가며 창을 쌓지 못하게 한다.
            guard line.contains(where: { $0.who.key == who.key }) || line.count < 4 else { return .fail(L("허용을 기다리는 프로그램이 너무 많다")) }
            answer = await ask(Ask(who: who, said: AgentBook.clean(said), work: Self.work(tool, args)))
        }
        switch answer {
        case .yes: book.met(said, used: true, who: who); return nil
        case .no: return .fail(L("사용자가 이 프로그램의 사용을 막았다. 다시 시도하지 말고, 쓰려면 Peeko의 \(place)에서 허용해 달라고 알린다"))
        case .later: return .fail(L("Peeko가 사용자에게 허용할지 묻는 창을 띄우고 답을 기다린다. 아직 아무 일도 하지 않았다. 그 창에서 답한 뒤 다시 시켜 달라고 알린다"))
        }
    }
    private func ask(_ a: Ask) async -> Answer {
        let key = a.who.key
        count += 1; let n = count
        return await withCheckedContinuation { c in
            waiting[key, default: [:]][n] = c
            if !line.contains(where: { $0.who.key == key }) { line.append(a); if line.count == 1 { present() } }
            Moment.after(patience) { [weak self] in self?.waiting[key]?.removeValue(forKey: n)?.resume(returning: .later) }
        }
    }
    /// 창의 단추를 눌렀다.
    func press(_ on: Bool) {
        guard let a = line.first, Moment.now - shown >= Self.calm else { return }
        // 묻는 사이에 목록에서 지웠어도 답은 남긴다.
        book.met(a.said, used: false, who: a.who)
        book.allow(on, key: a.who.key)
    }
    /// 답이 정해졌다. 설정에서 정했을 때도 여기로 온다. 창이 찍히지 않도록 사라진 다음에 일을 시작한다.
    private func settle(_ key: String, _ answer: Answer) {
        guard let i = line.firstIndex(where: { $0.who.key == key }) else { return }
        line.remove(at: i)
        let all = waiting.removeValue(forKey: key) ?? [:]
        func go() { all.values.forEach { $0.resume(returning: answer) }; if panel == nil, !line.isEmpty { present() } }
        guard i == 0, let p = panel else { go(); return }
        panel = nil; GateLook.hide(p, then: go)
    }
    /// 맡기기를 껐다. 묻던 것은 답하지 않은 것으로 둔다.
    func clear() {
        line = []; panel?.close(); panel = nil
        let all = waiting.values.flatMap(\.values); waiting = [:]
        all.forEach { $0.resume(returning: .no) }
    }

    private func present() {
        guard let a = line.first else { return }
        panel = GateLook.show(AgentGateView(ask: a) { [weak self] in self?.press($0) }, title: a.title, hidden: hidden)
        shown = Moment.now
    }

    /// 하려는 일을 사람 말로.
    static func work(_ tool: String, _ args: [String: Any], app: (String) -> String? = Agent.app) -> String {
        func text(_ k: String) -> String? { (args[k] as? String).map { AgentBook.clean($0, 200) }.flatMap { $0.isEmpty ? nil : $0 } }
        let window = text("window").map { AgentBook.clean(app($0) ?? $0, 30) }, file = text("path").map { AgentBook.clean(($0 as NSString).lastPathComponent, 40) }
        switch tool {
        case "windows": return L("열린 창 목록 보기")
        case "capture": return window.map { L("\($0) 창 찍기") } ?? L("전체 화면 찍기")
        case "open": return file.map { L("\($0) 열기") } ?? L("파일 열기")
        case "look": return L("편집 중인 그림 보기")
        case "annotate": return L("그림에 표시 넣기")
        case "hide_private": return L("그림의 개인정보 가리기")
        case "record_start": return window.map { L("\($0) 창 녹화하기") } ?? L("전체 화면 녹화하기")
        case "record_stop": return L("녹화 끝내기")
        case "watch": return L("편집 중인 동영상 보기")
        case "edit_video": return L("동영상 고치기")
        case "subtitles": return L("동영상에 자막 넣기")
        case "export": return file.map { L("\($0) 저장하기") } ?? L("편집한 것 저장하기")
        default: return AgentBook.clean(tool)
        }
    }
}

extension AgentGate.Ask {
    var sure: Bool { who.maker != nil }
    var title: String { L("\(sure ? who.name : L("확인되지 않은 프로그램"))에서 Peeko를 사용하려고 합니다") }
    /// 집은 ~로 줄인다. 긴 것은 화면에서 가운데를 줄이고, 마우스를 올리면 모두 보인다.
    var place: String { (who.file.map { ($0 as NSString).abbreviatingWithTildeInPath }).map { AgentBook.clean($0, 1000) } ?? L("알 수 없음") }
}

/// macOS가 권한을 물을 때의 모양을 따른다. 아이콘 하나, 굵은 한 문장, 조용한 설명, 나란한 단추 둘.
struct AgentGateView: View {
    let ask: AgentGate.Ask
    /// 뒤가 비치지 않게 그린다. 그림으로 떠서 볼 때 쓴다.
    var solid = false
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            face.accessibilityHidden(true)
            Text(ask.title).font(.system(size: 15, weight: .bold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            Text(ask.sure ? "화면을 찍고 녹화하고 편집할 수 있게 됩니다. 찍은 화면은 그 AI 서비스로 전해집니다."
                 : "직접 시킨 일이 아니라면 허용하지 마세요. 허용하면 화면을 찍고 녹화할 수 있습니다.")
                .font(.system(size: 12.5)).foregroundStyle(GateLook.quiet).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            VStack(alignment: .leading, spacing: 9) {
                line(L("지금 하려는 일"), ask.work)
                if let maker = ask.who.maker { line(L("개발자"), maker, mark: true) } else {
                    if !ask.said.isEmpty { line(L("스스로 밝힌 이름"), ask.said) }
                    line(L("위치‖파일"), ask.place, rows: 2).help(ask.place)
                }
            }.padding(.top, 14)
            // 자리는 늘 같고, 권하는 쪽만 파랗다.
            HStack(spacing: 8) {
                Button("허용 안 함") { answer(false) }.buttonStyle(GateChoice(main: !ask.sure)).keyboardShortcut(.cancelAction)
                Button("허용") { answer(true) }.buttonStyle(GateChoice(main: ask.sure))
            }.padding(.top, 18)
        }
        .modifier(GateLook.Frame(title: ask.title, solid: solid))
    }

    /// 부른 프로그램의 아이콘에 Peeko를 작게 얹는다.
    private var face: some View {
        Group {
            if let app = ask.who.app { Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable() } else {
                Image(systemName: ask.sure ? "apple.terminal.fill" : "questionmark").font(.system(size: ask.sure ? 25 : 24, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 47, height: 47)
                    .background(LinearGradient(colors: ask.sure ? [Color(white: 0.38), Color(white: 0.16)] : [Color(red: 1, green: 0.68, blue: 0.24), Color(red: 0.91, green: 0.45, blue: 0.04)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 11.5, style: .continuous))
            }
        }.frame(width: 56, height: 56)
            .overlay(alignment: .bottomTrailing) { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 27, height: 27).offset(x: 5, y: 3) }
            .padding(.leading, ask.who.app == nil ? -4 : -3)
    }
    private func line(_ name: String, _ value: String, mark: Bool = false, rows: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(name).font(.system(size: 11)).foregroundStyle(GateLook.quiet)
            HStack(spacing: 4) {
                Text(value).font(.system(size: 13, weight: .medium)).lineLimit(rows).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                if mark { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(.white, Color(nsColor: .controlAccentColor)).help("서명을 확인했습니다").accessibilityLabel("서명 확인됨") }
            }
        }.accessibilityElement(children: .combine)
    }
}
