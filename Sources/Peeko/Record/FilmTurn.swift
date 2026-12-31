import AppKit
import SwiftUI

/// 완성본을 어떻게 열었는지.
enum FilmTurn: Equatable {
    /// 완성본이 아니다.
    case plain
    /// 저장할 때의 편집을 이어 간다. touched면 저장한 뒤에 더 고친 것이 있다.
    case resumed(touched: Bool)
    /// 합쳐진 영상으로 열었다.
    case flat
    /// 원본을 찾지 못해 합쳐진 영상으로 열었다.
    case lost

    var told: String {
        switch self {
        case .plain, .flat: ""
        case .resumed(let touched): touched ? L("고치던 편집을 이어 갑니다") : L("저장할 때의 편집을 이어 갑니다")
        case .lost: L("원본이 없어 합쳐진 영상으로 열었습니다")
        }
    }
    /// 여기서 바꿀 수 있는 것. 알림의 단추와 파일 메뉴가 같은 말을 쓴다.
    var offer: String {
        switch self {
        case .plain, .resumed: L("완성본으로 열기")
        case .flat: L("이어서 편집")
        case .lost: L("원본 찾기…")
        }
    }
    /// 알림을 띄워 두는 동안(초). 원본이 없을 때는 읽고 고를 것이 있어 조금 길다.
    var stays: Double { self == .lost ? 10 : 6 }
}

extension MovieModel {
    /// 보이는 것이 예상과 다를 때만 알린다. 저장할 때 그대로면 처음 한 번만 알리고, 직접 고른 것은 알리지 않는다.
    var tells: Bool {
        switch turn {
        case .plain, .flat: false
        case .lost, .resumed(touched: true): true
        case .resumed(touched: false): Self.defaults?.bool(forKey: Pref.filmTold) != true
        }
    }
    /// 다 보았거나 단추를 눌렀을 때. 보기 전에 창을 닫았으면 다음에 다시 알린다.
    func hush() {
        if noticed, turn == .resumed(touched: false) { Self.defaults?.set(true, forKey: Pref.filmTold) }
        noticed = false
    }
}

/// 완성본을 열었을 때 화면 위에 잠깐 뜨는 알림. 마우스를 올려 두면 사라지지 않는다.
struct FilmNotice: View {
    let model: MovieModel
    @LocalState private var held = false
    @Still private var still
    /// 화면 위의 다른 안내가 비켜 설 높이.
    static let room: CGFloat = 46

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.allowsHitTesting(false)
            if model.noticed {
                HStack(spacing: 12) {
                    Text(model.turn.told).font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize()
                    Button { model.hush(); model.turnOver() } label: { Text(model.turn.offer).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 11).frame(height: 26).contentShape(Capsule()) }
                        .buttonStyle(Pill())
                }
                .foregroundStyle(.white).padding(.leading, 16).padding(.trailing, 6).frame(height: 38)
                .background(.black.opacity(0.76), in: Capsule(style: .circular)).overlay { Capsule(style: .circular).strokeBorder(.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
                .padding(.top, 12).onHover { held = $0 }
                .accessibilityElement(children: .contain).accessibilityLabel(model.turn.told)
                .transition(still ? .opacity : .opacity.combined(with: .offset(y: -10)))
                .task(id: held) {
                    guard !held else { return }
                    try? await Moment.wait(model.turn.stays)
                    if !Task.isCancelled { model.hush() }
                }
            }
        }
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.3), value: model.noticed)
    }
    private struct Pill: ButtonStyle {
        @LocalState private var over = false
        func makeBody(configuration c: Configuration) -> some View {
            c.label.background(.white.opacity(c.isPressed ? 0.34 : over ? 0.27 : 0.18), in: Capsule()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        }
    }
}
