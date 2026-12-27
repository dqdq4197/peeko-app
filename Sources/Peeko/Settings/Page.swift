import SwiftUI

// 설정 화면의 틀. 상자 없이 얇은 줄로 나누고, 설명은 그 항목의 이름 바로 아래에 둔다.

/// 설정 한 화면.
struct Page<Content: View>: View {
    @ViewBuilder let content: () -> Content
    static var side: CGFloat { 28 }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: content).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Self.side).padding(.bottom, 20)
        }
    }
}

/// 이름이 붙은 묶음. 안의 줄 사이에만 선이 보인다.
struct PageGroup<Content: View>: View {
    let title: String?
    var note: String?
    @ViewBuilder let content: () -> Content
    init(_ title: String?, note: String? = nil, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.note = note; self.content = content }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader) }
            if let note { PageNote(note).padding(.top, 3) }
            VStack(alignment: .leading, spacing: 0, content: content)
                // 줄마다 위에 선을 긋고 맨 위의 것만 덮는다. 조건에 따라 줄이 생기거나 없어져도 맞는다.
                .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .windowBackgroundColor)).frame(height: 1).allowsHitTesting(false) }
        }
    }
}

/// 묶음 안의 한 줄.
struct PageRow<Content: View>: View {
    var gap: CGFloat = 9
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().padding(.vertical, gap).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .top) { Divider() }
    }
}

/// 왼쪽에 이름과 설명, 오른쪽에 값.
struct PageLine<Control: View>: View {
    let title: String
    var note: String?, gap: CGFloat
    @ViewBuilder let control: () -> Control
    init(_ title: String, note: String? = nil, gap: CGFloat = 9, @ViewBuilder control: @escaping () -> Control) { self.title = title; self.note = note; self.gap = gap; self.control = control }
    var body: some View {
        PageRow(gap: gap) {
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    if let note { PageNote(note) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8, content: control).labelsHidden().fixedSize()
            }.frame(minHeight: 22)
        }
    }
}

/// 켜고 끄는 한 줄.
struct PageSwitch: View {
    let title: String
    var note: String?
    @Binding var on: Bool
    @Environment(\.isEnabled) private var enabled
    init(_ title: String, note: String? = nil, isOn: Binding<Bool>) { self.title = title; self.note = note; _on = isOn }
    var body: some View {
        PageLine(title, note: note) { Toggle(title, isOn: $on).toggleStyle(.switch).controlSize(.small).accessibilityHint(note ?? "") }.opacity(enabled ? 1 : 0.5)
    }
}

struct PageNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
