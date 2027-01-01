import SwiftUI

/// 설정의 '보관함'과 '저장 공간'.
struct VaultSections: View {
    @ObservedObject var keeper = VaultKeeper.shared
    @AppStorage(Pref.tidyDays) private var days = 0
    @LocalState private var looking = false
    /// Finder에서 폴더를 끌고 와 있는지.
    @LocalState private var dropping = false
    /// 폴더 위에 포인터가 있는지.
    @LocalState private var over = false
    @Still private var still

    var body: some View {
        // 보관함이 바뀔 때마다 다시 읽는다.
        let _ = keeper.version, set = Vault.isSet, here = Vault.spot(), left = Vault.waiting.count, lost = set && here == nil
        PageGroup(L("보관함"), note: !set ? L("폴더를 고르거나 끌어다 놓으면, 찍은 것이 저장하지 않아도 그 폴더에 바로 생깁니다")
                  : here == nil ? L("그동안에도 캡처와 녹화는 계속할 수 있습니다") : L("찍은 것이 바로 생깁니다. 폴더에 있던 다른 파일은 건드리지 않습니다")) {
            PageRow { HStack(spacing: 12) {
                // 폴더를 누르면 Finder에서 열린다. 오른쪽에는 바꾸는 단추만 둔다.
                Button { if let u = set ? here : Vault.inside { NSWorkspace.shared.open(u) } } label: { HStack(spacing: 12) {
                    Image(systemName: dropping ? "arrow.down" : lost ? "externaldrive.badge.questionmark" : "folder.fill").font(.system(size: 17)).contentTransition(still ? .identity : .symbolEffect(.replace))
                        .foregroundStyle(lost && !dropping ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                        .frame(width: 40, height: 40).background(dropping ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(dropping ? L("이 폴더에 두기") : set ? Self.name(Vault.chosen) : L("기본 폴더")).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            if !lost, !dropping { Image(systemName: "arrow.right.circle.fill").font(.system(size: 12)).foregroundStyle(over ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary)) }
                        }
                        Text(dropping ? L("놓으면 새 캡처가 여기에 생깁니다") : !set ? L("이 Mac의 Peeko 전용 폴더입니다") : lost ? L("폴더를 찾을 수 없습니다") : Self.path(here!)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }.contentShape(Rectangle()) }
                .buttonStyle(.plain).allowsHitTesting(!lost).onHover { over = $0 }.help(lost ? "" : "Finder에서 보기").accessibilityHint(lost ? "" : "Finder에서 봅니다")
                Spacer(minLength: 8)
                if set {
                    Menu("바꾸기") {
                        Button("다른 폴더 고르기…") { keeper.pick() }
                        Button("기본 폴더로 되돌리기") { keeper.change(to: nil) }
                    }.fixedSize().disabled(keeper.moving != nil)
                } else { Button("바꾸기…") { keeper.pick() }.disabled(keeper.moving != nil) }
            }.contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                guard keeper.moving == nil, let u = urls.first(where: \.hasDirectoryPath) else { return false }
                keeper.change(to: u); return true
            } isTargeted: { on in withAnimation(still ? nil : .snappy(duration: 0.2)) { dropping = on } } }
            if let p = keeper.moving {
                PageLine(L("보관함으로 옮기는 중")) { ProgressView(value: p).frame(width: 160) }
            } else if left > 0 {
                PageRow { HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 17)).foregroundStyle(.orange).accessibilityHidden(true)
                    Text(notice(left, lost: lost)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !lost { Button("지금 옮기기") { keeper.settle() } }
                } }
            }
        }
        .animation(still ? nil : .snappy(duration: 0.25), value: keeper.version)
        PageGroup(L("저장 공간")) {
            PageRow {
                VStack(alignment: .leading, spacing: 9) {
                    HStack { Text("Peeko가 쓰는 공간").font(.system(size: 13)); Spacer(); Text(keeper.room.map { DiskRoom.text($0.total) } ?? L("재는 중")).fontWeight(.semibold).monospacedDigit().foregroundStyle(keeper.room == nil ? .secondary : .primary) }
                    RoomBar(room: keeper.room ?? .init())
                }
            }
            PageLine(L("오래된 캡처 정리"), note: days == 0 ? L("켜면 찍기만 하고 저장하지 않은 것을 휴지통으로 옮깁니다. 저장한 것과 완성본, 완성본의 원본은 남습니다") : L("찍기만 하고 저장하지 않은 것을 휴지통으로 옮깁니다. 저장한 것과 완성본, 완성본의 원본은 남습니다")) {
                Picker("오래된 캡처 정리", selection: Binding(get: { days }, set: choose)) {
                    Text("하지 않음").tag(0)
                    ForEach([30, 90, 365], id: \.self) { Text($0 == 365 ? "1년이 지나면" : "\($0)일이 지나면").tag($0) }
                }.disabled(looking)
            }
        }
        .onAppear { keeper.measure() }
    }
    private func notice(_ n: Int, lost: Bool) -> String {
        if lost { return L("새 캡처 \(n)개를 기본 폴더에 두었습니다. \(Vault.chosen?.hasPrefix("/Volumes/") == true ? L("디스크를 다시 연결하면") : L("폴더를 다시 찾으면")) 옮깁니다.") }
        return keeper.trouble.map { L("\(n)개를 옮기지 못했습니다. \($0)") } ?? L("쓰고 있는 \(n)개는 다 쓴 뒤에 옮깁니다.")
    }
    /// 켜자마자 많은 것이 사라져 놀라지 않도록 먼저 알려 준다.
    private func choose(_ d: Int) {
        guard d > 0, days == 0 || d < days else { days = d; return }
        looking = true
        Task {
            let list = await VaultKeeper.old(d); looking = false
            if !list.isEmpty {
                let a = NSAlert(); a.messageText = L("지금 \(list.count)개를 휴지통으로 옮깁니다")
                a.informativeText = L("\(d == 365 ? L("1년") : L("\(d)일")) 넘게 그대로 둔, 저장하지 않은 캡처입니다. 저장한 것과 완성본은 옮기지 않습니다. 앞으로도 그만큼 지나면 옮깁니다.")
                a.addButton(withTitle: L("정리 켜기")); a.addButton(withTitle: L("취소"))
                guard await VaultKeeper.ask(a) == .alertFirstButtonReturn else { return }
            }
            days = d; VaultKeeper.shared.clean()
        }
    }
    static func name(_ path: String?) -> String { path.map { FileManager.default.displayName(atPath: $0) } ?? "" }
    /// 사람이 읽는 자리. iCloud Drive는 실제 자리가 복잡해 이름으로 바꾼다.
    static func path(_ u: URL, home: String = NSHomeDirectory()) -> String {
        let up = u.deletingLastPathComponent().path, cloud = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        for (root, name) in [(cloud, "iCloud Drive"), (home, "")] where up == root || up.hasPrefix(root + "/") {
            let rest = up.dropFirst(root.count).split(separator: "/").map(String.init)
            var at = root, out = name.isEmpty ? [] : [name]
            for r in rest { at += "/" + r; out.append(FileManager.default.displayName(atPath: at)) }
            return out.isEmpty ? L("홈 폴더") : out.joined(separator: " › ")
        }
        return (FileManager.default.componentsToDisplay(forPath: up) ?? [up]).joined(separator: " › ")
    }
}

/// 무엇이 얼마나 쓰는지 보여 주는 막대.
private struct RoomBar: View {
    let room: Vault.Room
    @Still private var still
    private var parts: [(name: String, size: Int64, tint: Color)] { [(L("동영상‖여럿"), room.movies, .indigo), (L("이미지‖여럿"), room.images, .teal), (L("원본‖여럿"), room.sources, .gray)] }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let shown = parts.filter { $0.size > 0 }, wide = max(0, g.size.width - CGFloat(max(0, shown.count - 1)) * 2 - CGFloat(shown.count) * 3)
                HStack(spacing: 2) {
                    ForEach(shown, id: \.name) { p in Rectangle().fill(p.tint).frame(width: 3 + wide * CGFloat(Double(p.size) / Double(max(1, room.total)))) }
                    if shown.isEmpty { Rectangle().fill(.primary.opacity(0.08)) }
                }
            }.frame(height: 9).clipShape(RoundedRectangle(cornerRadius: 4.5)).animation(still ? nil : .snappy(duration: 0.35), value: room)
            HStack(spacing: 14) {
                ForEach(parts.filter { $0.size > 0 }, id: \.name) { p in
                    HStack(spacing: 5) { Circle().fill(p.tint).frame(width: 7, height: 7); Text(p.name); Text(DiskRoom.text(p.size)).monospacedDigit() }
                }
            }.font(.system(size: 11.5)).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
}
