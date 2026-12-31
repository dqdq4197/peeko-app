import AppKit
import SwiftUI

extension MovieModel {
    /// 남길 구간의 처음부터 잰 재생 위치.
    var spot: Double { min(trim.length, max(0, reel.joined(time) - trim.start)) }
    /// 멈춰 있으면 0.1초까지, 재생 중에는 초만 적는다. 반올림하면 0:60.0이 나올 수 있어 버린다.
    static func clock(_ t: Double, fine: Bool) -> String {
        let n = Int((max(0, t) * 10 + 1e-3).rounded(.down)), s = n / 10
        return fine ? String(format: "%d:%02d.%d", s / 60, s % 60, n % 10) : String(format: "%d:%02d", s / 60, s % 60)
    }
    /// 딱 떨어지면 소수점을 적지 않는다: 20초, 13.4초, 1:05.
    static func whole(_ t: Double) -> String {
        guard t < 60 else { return seconds(t) }
        let n = String(format: "%.1f", t); return L("\(n.hasSuffix(".0") ? String(n.dropLast(2)) : n)초")
    }
}

/// 재생선에 맞추는 곳. 때에서는 분과 초의 가운데이고, 정하지 않은 것은 제 가운데다.
private enum OnHead: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d[HorizontalAlignment.center] } }
extension HorizontalAlignment { static let head = HorizontalAlignment(OnHead.self) }

/// 재생선 위에 붙은 때. 멈춰 있으면 소수점과 가위가 옆으로 나오고, 때를 잡아 끌면 재생선이 따라온다.
/// 재생하고 멈출 때 숫자가 튀지 않게 분과 초는 늘 재생선 위에 두고, 나머지만 나왔다 들어간다.
struct HeadTime: View {
    static let height: CGFloat = 24
    /// 재생선에서 가위와 그 이름까지 다 펼친 끝까지.
    static let reach: CGFloat = 92
    let model: MovieModel
    let held: Bool, grab: (CGFloat) -> Void, drop: () -> Void
    /// 재생선이 보이는 곳의 왼쪽(-1)이나 오른쪽(1)에 있으면 그쪽 끝에 붙어, 누르면 데려온다.
    var away = 0, back: () -> Void = {}
    /// 오른쪽 끝에서는 자리가 없어 가위가 왼쪽에 나온다.
    var flipped = false
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        let cuts = !model.playing && !held && model.take == nil && model.canSplit && away == 0, fine = !model.playing || model.take != nil
        let geared = model.playing && model.take == nil && away == 0 && (model.gait != 1 || model.looping)
        let now = MovieModel.clock(model.spot, fine: fine), main = fine ? String(now.dropLast(2)) : now
        HStack(spacing: 0) {
            if away < 0 { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).padding(.leading, 9).padding(.trailing, -5) }
            if cuts, flipped { scissors; line }
            if geared, flipped { gear; line }
            HStack(spacing: 0) {
                Text(main).alignmentGuide(.head) { $0[HorizontalAlignment.center] }
                if fine { Text(now.suffix(2)).transition(.opacity) }
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize().padding(.leading, (cuts || geared) && flipped ? 7 : 10).padding(.trailing, (cuts || geared) && !flipped ? 7 : 10).frame(height: Self.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { grab($0.translation.width) }.onEnded { _ in drop() })
            .onTapGesture { if away != 0 { back() } }
            .help(away == 0 ? "재생 위치. 끌어서 옮길 수 있습니다" : "눌러서 재생 위치로 가기").accessibilityElement(children: .ignore).accessibilityLabel("재생 위치 \(now)")
            if away > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).padding(.leading, -5).padding(.trailing, 9) }
            if cuts, !flipped { line; scissors }
            if geared, !flipped { line; gear }
        }
        .foregroundStyle(model.take?.hot == true ? .white : Color.headText).background { Capsule().fill(model.take?.hot == true ? Color.take : .head).shadow(color: .black.opacity(0.3), radius: 2, y: 1) }
        // 왼쪽으로 펼칠 때 폭을 천천히 바꾸면 숫자가 밀렸다가 돌아온다.
        .animation(still || flipped ? nil : .snappy(duration: 0.18), value: cuts).animation(still || flipped ? nil : .snappy(duration: 0.18), value: over).animation(still || flipped ? nil : .snappy(duration: 0.18), value: geared)
    }
    private var line: some View { Rectangle().fill(Color.headText.opacity(0.22)).frame(width: 1, height: 12) }
    /// 보통과 다르게 재생할 때만 나온다: 되풀이, 방향, 빠르기.
    private var gear: some View {
        HStack(spacing: 4) {
            if model.looping { Image(systemName: "repeat").font(.system(size: 10.5, weight: .semibold)) }
            if model.gait != 1 {
                Image(systemName: model.gait < 0 ? "backward.fill" : "forward.fill").font(.system(size: 9.5, weight: .semibold))
                if abs(model.gait) != 1 { Text(ZoomLane.name(abs(model.gait))).font(.system(size: 11, weight: .semibold).monospacedDigit()) }
            }
        }
        .fixedSize().padding(.leading, flipped ? 10 : 7).padding(.trailing, flipped ? 7 : 10).frame(height: Self.height)
        .accessibilityElement(children: .ignore).accessibilityLabel((model.looping ? L("되풀이 ") : "") + (model.gait < 0 ? L("거꾸로 ") : "") + (abs(model.gait) == 1 ? "" : ZoomLane.name(abs(model.gait))))
        .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
    }
    private var scissors: some View {
        Button { model.split(); NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) } label: {
            HStack(spacing: 4) {
                Image(systemName: "scissors").font(.system(size: 11.5, weight: .semibold))
                if over { Text("나누기").font(.system(size: 11, weight: .semibold)).fixedSize().transition(.opacity) }
            }.padding(.leading, flipped ? 10 : 7).padding(.trailing, flipped ? 7 : 10).frame(height: Self.height).contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0 }.onDisappear { over = false }.help("여기서 나누기 (S)").accessibilityLabel("여기서 나누기")
        .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
    }
    private struct Press: ButtonStyle {
        func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.55 : 1).scaleEffect(c.isPressed ? 0.9 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed) }
    }
}

/// 다른 그림으로 바뀌는 아이콘. 앞의 것이 작아지며 사라지고 새것이 커지며 나온다.
///
/// `.symbolEffect(.replace)`는 모양이 바뀌는 0.5초 동안 장면마다 그림을 새로 그리고 화면에 나갈 때까지 기다려,
/// 바로 그때 시작하는 재생이 늦어진다. 이미 그린 두 그림을 움직이기만 하면 기다리지 않는다.
struct SwapIcon: View {
    let name: String
    @Still private var still
    var body: some View {
        ZStack { Image(systemName: name).id(name).transition(still ? .opacity : .scale(scale: 0.55).combined(with: .opacity)) }
            .animation(still ? nil : .snappy(duration: 0.18), value: name)
    }
}

/// 필름과 같은 높이의 재생 단추.
struct PlayButton: View {
    static let width: CGFloat = 32
    let model: MovieModel
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        Button { model.togglePlay() } label: {
            SwapIcon(name: model.take != nil ? "stop.fill" : model.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .medium)).foregroundStyle(model.take != nil ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(0.9)))
                .frame(width: Self.width, height: 48).background(Color.take.opacity(model.take != nil ? 1 : 0), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(Press(over: over)).onHover { over = $0 }.keyboardShortcut(.space, modifiers: [])
        .help("재생/일시정지 (Space)\n거꾸로 J, 멈춤 K, 앞으로 L. 다시 누르면 더 빠르게\n고른 것만 되풀이 /\n한 장면씩 ← →, 1초씩 ⇧← ⇧→\n클릭한 때와 자른 곳으로 ↑ ↓\n고른 것 옮기기 ⌥← ⌥→").accessibilityLabel(model.take != nil ? "녹음 멈추기" : model.playing ? "일시정지" : "재생")
        .animation(still ? nil : .snappy(duration: 0.18), value: model.playing)
    }
    private struct Press: ButtonStyle {
        let over: Bool
        @Environment(\.isEnabled) private var enabled
        @Still private var still
        func makeBody(configuration c: Configuration) -> some View {
            c.label.scaleEffect(c.isPressed && !still ? 0.88 : 1)
                .background(.primary.opacity(c.isPressed ? 0.2 : over && enabled ? 0.14 : 0.09), in: RoundedRectangle(cornerRadius: 8)).contentShape(RoundedRectangle(cornerRadius: 8))
                .opacity(enabled ? 1 : 0.4).animation(.easeOut(duration: 0.12), value: c.isPressed).animation(.easeOut(duration: 0.12), value: over)
        }
    }
}

/// 재생선 위에 가운데를 맞춰 놓는다. 끝에서는 줄 밖으로 나가지 않게 안쪽에 머문다.
struct Perch: ViewModifier {
    let x: CGFloat, width: CGFloat
    /// 늘린 줄의 흐려지는 끝에 묻히지 않게 들여놓는 폭.
    var inset: CGFloat = 0
    /// 재생선 끝에서 조금 띄운 높이. 시간 줄 위의 여백은 이만큼 남겨 둔다.
    static let room = HeadTime.height + 10
    func body(content: Content) -> some View {
        content.alignmentGuide(.leading) { d in -min(max(x - d[HorizontalAlignment.head], inset), max(inset, width - d.width - inset)) }.alignmentGuide(.top) { _ in Self.room }
    }
    static func left(_ x: CGFloat, _ own: CGFloat, _ width: CGFloat) -> CGFloat { max(0, min(width - own, x - own / 2)) }
}

/// 저장될 길이. 짧아지면 숫자가 굴러 바뀌고, 줄어든 만큼을 잠깐 보여 준다.
struct TotalTime: View {
    let model: MovieModel
    @LocalState private var cut: Double?
    @LocalState private var fade: Task<Void, Never>?
    @Still private var still
    var body: some View {
        let t = model.trim.length
        HStack(spacing: 6) {
            // 끝을 당기는 동안에는 소수점을 늘 적어 옆의 단추가 흔들리지 않게 한다.
            Text("전체 \(model.before == nil ? MovieModel.whole(t) : MovieModel.seconds(t))")
            if let cut { Text("−\(MovieModel.seconds(cut))").foregroundStyle(Color.saved).transition(.opacity.combined(with: .offset(x: still ? 0 : -6))) }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize()
        .animation(still || model.before != nil ? nil : .snappy(duration: 0.35), value: t).animation(still ? nil : .snappy(duration: 0.24), value: cut)
        .help("저장될 길이").accessibilityElement(children: .ignore).accessibilityLabel("저장될 길이 \(MovieModel.whole(t))")
        .onChange(of: t) { old, new in
            fade?.cancel()
            guard model.before == nil, old - new > 0.05 else { cut = nil; return }
            cut = old - new
            fade = Task { try? await Moment.wait(2.4); if !Task.isCancelled { cut = nil } }
        }
        .onDisappear { fade?.cancel() }
    }
}

extension Color {
    private static func pair(_ light: NSColor, _ dark: NSColor) -> Color { Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }) }
    /// 재생선과 거기 붙은 때. 밝은 창에서 희면 배경에 묻힌다.
    static let head = pair(NSColor(white: 0.13, alpha: 1), .white), headText = pair(.white, NSColor(white: 0.13, alpha: 1)), headEdge = pair(NSColor(white: 1, alpha: 0.9), NSColor(white: 0, alpha: 0.35))
    /// 목소리 글자.
    static let sayText = pair(NSColor(srgbRed: 0.04, green: 0.34, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.5, green: 0.82, blue: 0.95, alpha: 1))
    /// 줄어든 길이. 밝은 창에서는 노란 글자가 흐려 보여 더 짙게 쓴다.
    static let saved = pair(NSColor(srgbRed: 0.6, green: 0.4, blue: 0, alpha: 1), NSColor(srgbRed: 1, green: 0.79, blue: 0.2, alpha: 1))
}
