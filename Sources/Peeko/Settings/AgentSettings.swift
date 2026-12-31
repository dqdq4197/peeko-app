import AppKit
import SwiftUI

/// Claude Code 같은 AI 에이전트가 Peeko를 쓰게 하는 설정.
struct AgentSettings: View {
    /// 에이전트에게 켜는 방법을 알려 줄 때도 쓰는 이름.
    nonisolated static let allow = L("에이전트에게 캡처, 녹화, 편집 맡기기")
    nonisolated static let sample = L("이 창을 찍어서 순서대로 번호를 달아 줘")
    @AppStorage(Pref.agent) private var agent = false
    @ObservedObject var book = AgentBook.shared
    @LocalState private var copied = false
    @Still private var still

    var body: some View {
        let rows = book.rows
        Page {
            PageGroup(nil) {
                PageSwitch(Self.allow, note: L("처음 쓰는 에이전트는 허용할지 묻고, 본 화면은 그 AI 서비스로 전해집니다"), isOn: $agent)
                    .help("찍을 때마다 화면에 알리고, 고친 것은 ⌘Z로 되돌립니다. 마이크와 카메라는 쓰지 않습니다")
            }
            if agent {
                PageGroup(L("내 에이전트")) {
                    ForEach(rows) { AgentRow(row: $0, book: book).transition(.opacity) }
                    PageLine(rows.isEmpty ? L("쓰는 에이전트 연결") : L("다른 에이전트"), note: rows.isEmpty ? L("Claude Code, Codex, Cursor 등을 연결할 수 있습니다") : nil) {
                        Menu("고르기") {
                            ForEach(book.rest, id: \.self) { k in Button(k.title) { book.connect(k.rawValue) } }
                            if !book.rest.isEmpty { Divider() }
                            Button("그 밖의 에이전트") { book.connect(AgentBook.other) }
                        }.accessibilityLabel("연결할 에이전트 고르기")
                    }
                }.transition(.opacity)
                if book.linked {
                    PageGroup(L("이렇게 말해 보세요")) {
                        PageLine("“\(Self.sample)”") {
                            Button(copied ? "복사됨" : "복사") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Self.sample, forType: .string); copied = true
                                Task { try? await Moment.wait(1.6); copied = false }
                            }
                        }
                    }.transition(.opacity)
                }
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.28), value: rows)
        .animation(still ? nil : .easeOut(duration: 0.28), value: agent)
        .onAppear { book.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in book.refresh() }
        .onChange(of: agent) { Agent.sync() }
    }
}

/// 에이전트 한 줄. 자리는 그대로 두고 오른쪽만 '연결'에서 '연결됨'까지 바뀐다.
private struct AgentRow: View {
    let row: AgentBook.Row
    @ObservedObject var book: AgentBook
    /// 화면이 열린 채로 연결되었는지.
    @LocalState private var fresh = false
    @LocalState private var guide = false
    private var linked: Bool { if case .linked = row.state { true } else { false } }
    private var note: String? { if case .asked(let n) = row.state { n } else { row.note } }

    var body: some View {
        PageLine(row.title, note: note) {
            switch row.state {
            case .idle: Button("연결") { book.connect(row.id) }.accessibilityLabel("\(row.title) 연결")
            case .asked:
                Button { guide = true } label: { Image(systemName: "questionmark.circle").font(.system(size: 15)).foregroundStyle(.secondary).contentShape(.circle) }
                    .buttonStyle(.plain).help("연결 방법 보기").accessibilityLabel("\(row.title) 연결 방법 보기")
                    .popover(isPresented: $guide, arrowEdge: .bottom) { AgentGuide(kind: AgentKind(rawValue: row.id)) }
                let now = book.copied == row.id
                Button { book.connect(row.id) } label: {
                    if now { Label("복사됨", systemImage: "checkmark").labelStyle(.titleAndIcon) } else { Text(book.pastes(row.id) ? "다시 복사" : "다시 열기") }
                }
            case .linked(let used):
                HStack(spacing: 7) {
                    LinkDot(fresh: fresh)
                    TimelineView(.everyMinute) { _ in Text(AgentBook.when(used, now: Date())).font(.callout).foregroundStyle(.secondary) }
                }.accessibilityElement(children: .combine)
                Menu {
                    Button("사용 막기") { book.allow(false, id: row.id) }
                    Button(book.pastes(row.id) ? "연결 방법 다시 복사" : "다시 연결") { book.connect(row.id) }
                    Button("목록에서 지우기") { book.forget(row.id) }
                } label: { Image(systemName: "ellipsis").accessibilityLabel("\(row.title) 더 보기") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .help("목록에서 지우면 다음에 쓸 때 다시 묻습니다. 에이전트의 설정은 남습니다")
            case .blocked:
                Text("막음").font(.callout).foregroundStyle(.secondary).padding(.trailing, 6)
                Button("허용") { book.allow(true, id: row.id) }.accessibilityLabel("\(row.title) 허용")
            }
        }
        .contextMenu { if row.state == .blocked { Button("목록에서 지우기") { book.forget(row.id) } } }
        .onChange(of: linked) { _, now in if now { fresh = true; guide = false } }
    }
}

/// 연결된 것을 알리는 초록 점. 막 연결되었을 때 한 번만 퍼진다.
private struct LinkDot: View {
    /// 화면을 열 때 이미 연결되어 있던 것은 퍼지지 않는다.
    let fresh: Bool
    @Still private var still
    @LocalState private var spread = false
    var body: some View {
        Circle().fill(.green).frame(width: 7, height: 7)
            .background { if fresh, !still { Circle().fill(.green).opacity(spread ? 0 : 0.35).scaleEffect(spread ? 3.2 : 1) } }
            .onAppear { go() }.onChange(of: fresh) { go() }
            .accessibilityHidden(true)
    }
    private func go() { if fresh, !still, !spread { withAnimation(.easeOut(duration: 0.8)) { spread = true } } }
}
