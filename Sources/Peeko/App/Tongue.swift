import AppKit
import SwiftUI

/// Peeko의 화면에 쓰는 말. 고르지 않으면 Mac의 언어를 따른다.
///
/// 시스템 설정의 '언어 및 지역'에서 앱마다 고르는 것과 같은 값(AppleLanguages)에 적으므로 어느 쪽에서 바꿔도 같다.
/// 켜질 때 한 번 정해지므로 다시 켜야 바뀐다.
@MainActor
final class Tongue: ObservableObject {
    static let shared = Tongue()
    nonisolated static let key = "AppleLanguages"
    /// 앱에 들어 있는 말. 맞는 것이 없을 때 쓰는 영어를 앞에 둔다.
    nonisolated static let all: [String] = { let l = Bundle.main.localizations.filter { $0 != "Base" }.sorted(); return l.filter { $0 == "en" } + l.filter { $0 != "en" } }()
    /// 이름은 그 말로 적는다. 읽지 못하는 말로 바뀌어도 제 말을 찾을 수 있다.
    nonisolated static func name(_ t: String) -> String { let l = Locale(identifier: t); return l.localizedString(forIdentifier: t)?.capitalized(with: l) ?? t }
    /// 점검할 때만 정한다. 점검하는 Mac의 언어에 따라 설정에 줄이 늘거나 받아쓰기의 언어가 달라지지 않게 한다.
    nonisolated(unsafe) static var forced: [String]?
    /// Mac의 언어. 앱에서 따로 고른 것은 세지 않는다.
    nonisolated static var mac: [String] { forced ?? UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String] ?? Locale.preferredLanguages }
    nonisolated static func fit(_ wants: [String]) -> String { Bundle.preferredLocalizations(from: all, forPreferences: wants).first ?? "en" }

    private let book: UserDefaults, domain: String, mac: () -> [String], busy: @MainActor (String) -> String?, again: @MainActor (@escaping () -> Void) -> Void, update: @MainActor () -> String?
    /// 지금 보여 주는 말.
    let now: String
    /// 고른 말. nil이면 Mac의 언어를 따른다.
    @Published private(set) var pick: String?
    /// 다음에 켜질 때 보여 줄 말.
    @Published private(set) var next: String
    /// 기다리는 까닭.
    @Published private(set) var pending: String?
    @Published private(set) var leaving = false
    private let patience = Patience()

    init(_ book: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "", now: String = Bundle.main.preferredLocalizations.first ?? "ko", mac: @escaping () -> [String] = { Tongue.mac },
         busy: @escaping @MainActor (String) -> String? = { Chore.now?.tongue($0) }, again: @escaping @MainActor (@escaping () -> Void) -> Void = { Comeback.settings = true; WelcomeWindow.relaunch(quiet: true, failed: $0) },
         update: @escaping @MainActor () -> String? = { Updates.shared.pending }) {
        self.book = book; self.domain = domain; self.now = now; self.mac = mac; self.busy = busy; self.again = again; self.update = update; next = now
        refresh()
    }
    /// 시스템 설정에서 바꿨을 수 있어 다시 읽는다.
    func refresh() {
        let mine = book.persistentDomain(forName: domain)?[Self.key] as? [String]
        let p = mine.flatMap { $0.isEmpty ? nil : Self.fit($0) }, n = p ?? Self.fit(mac())
        if p != pick { pick = p }
        if n != next { next = n }
        if n == now { wait(nil) }
    }
    func choose(_ t: String?) {
        if let t { book.set([t], forKey: Self.key) } else { book.removeObject(forKey: Self.key) }
        wait(nil); refresh()
    }
    /// 바꾼 말로 다시 켠다. 하던 일이 있으면 끝난 뒤에 켠다.
    func restart(every s: Double = 1) {
        guard !leaving, next != now else { return }
        // 새 버전이 켜지기를 기다리고 있으면 그때 언어도 바뀐다. 따로 켜면 두 번 켜진다.
        if let u = update() { HUD.show(u); return }
        let go = { [weak self] in
            guard let self, next != now else { return }
            leaving = true; book.synchronize()
            again { [weak self] in self?.leaving = false; HUD.show(L("Peeko를 다시 켜지 못했습니다. 종료한 뒤 직접 열어 주세요")) }
        }
        if !patience.hold(every: s, busy: { [weak self] in self.flatMap { $0.busy($0.next) } }, told: { [weak self] in if self?.pending != $0 { self?.pending = $0 } }, go) { go() }
    }
    func cancel() { wait(nil) }
    private func wait(_ n: String?) { patience.stop(); if pending != n { pending = n } }
}

/// 설정의 언어 줄. 바꾼 뒤의 안내는 고른 말로 적어, 지금 화면의 말을 읽지 못하는 사람도 마칠 수 있게 한다.
struct TongueLines: View {
    @ObservedObject var tongue: Tongue
    var body: some View {
        PageLine(L("언어")) {
            Picker(L("언어"), selection: Binding(get: { tongue.pick }, set: { tongue.choose($0) })) {
                Text("Mac 설정 따르기").tag(String?.none)
                Divider()
                ForEach(Tongue.all.sorted { Tongue.name($0) < Tongue.name($1) }, id: \.self) { Text(verbatim: Tongue.name($0)).tag(String?.some($0)) }
            }
        }
        if tongue.next != tongue.now {
            PageLine(tongue.pending ?? L("Peeko를 다시 켜면 바뀝니다", in: tongue.next)) {
                if tongue.pending != nil { Button(L("취소", in: tongue.next)) { tongue.cancel() } }
                else { Button(L("지금 다시 켜기", in: tongue.next)) { tongue.restart() }.disabled(tongue.leaving) }
            }.transition(.opacity)
        }
    }
}
