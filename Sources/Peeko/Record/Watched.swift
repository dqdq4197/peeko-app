import Observation
import SwiftUI

/// 편집 창의 모델이 가진 값. 화면은 자기가 읽은 값이 바뀔 때만 다시 그려진다.
///
/// `@Published`는 무엇이 바뀌든 모델을 보는 화면을 모두 다시 그리게 한다. 재생하는 동안에는 때가 1초에 서른 번 바뀌므로,
/// 자막이 수천 줄인 긴 영상에서는 그것만으로 화면이 멈춘다.
@propertyWrapper
struct Watched<Value> {
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    @available(*, unavailable, message: "MovieModel 안에서만 쓴다") var wrappedValue: Value { get { fatalError() } set { fatalError() } }   // 옮기지 않음: 컴파일러가 하는 말
    static subscript(_enclosingInstance o: MovieModel, wrapped key: ReferenceWritableKeyPath<MovieModel, Value>, storage store: ReferenceWritableKeyPath<MovieModel, Watched<Value>>) -> Value {
        get { o.watching.access(o, keyPath: key); return o[keyPath: store].value }
        set { o.watching.withMutation(of: o, keyPath: key) { o[keyPath: store].value = newValue } }
    }
}

/// 자주 바뀌는 값을 읽는 작은 조각. 여기서 읽은 것이 바뀌면 여기만 다시 그려지고, 이것을 담은 큰 화면은 그대로 있다.
struct Own<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// 이은 때로 옮긴 것들. 원본이 바뀌었을 때만 다시 셈한다. 무엇이 바뀌었는지는 고칠 때마다 느는 번호로 안다.
struct Placed {
    /// 고칠 때마다 는다.
    var reel = 0, zooms = 0, notes = 0, captions = 0, says = 0, signs = 0
    struct ZoomKey: Equatable { var reel: Int, zooms: Int, on: Bool, slot: CGSize, smooth: Double, crop: CGRect? }
    struct NoteKey: Equatable { var reel: Int, notes: Int }
    struct BoxKey: Equatable { var zoom: ZoomKey, note: NoteKey, card: CGSize, pan: MovieModel.PanKey? }
    var shown: (key: ZoomKey, all: [Zoom])?, laid: (key: NoteKey, all: [Zoom])?
    var words: (key: NoteKey, all: [Note], steps: [UUID: Int])?
    struct SignKey: Equatable { var reel: Int, signs: Int, glide: Int, stock: Stock }
    struct RideKey: Equatable { var turn: Int, stock: Stock, root: Root, p: CGPoint }
    var secrets: (key: SignKey, on: [SignFilm.Item], off: [SignFilm.Item])?
    var items: (key: SignKey, all: [SignFilm.Item])?, rows: (key: NoteKey, rows: [UUID: Int])?
    var glides: (turn: Int, stock: Stock, all: [[Glide.Step]])?, rides: [UUID: (key: RideKey, ride: Ride)] = [:]
    var boxes: (key: BoxKey, all: [(start: Double, end: Double, box: CGRect)])?
}
