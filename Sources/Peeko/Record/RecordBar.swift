import AVFoundation
import AppKit
import SwiftUI

struct Microphone: Identifiable, Equatable {
    let id: String, name: String
    static func all() -> [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }
}

/// 녹화 설정 막대의 상태. 바꾼 값은 바로 저장되어 설정 창과 다음 녹화에도 쓰인다.
@MainActor
final class RecordBarModel: ObservableObject {
    static var lastRatio = 0
    enum Drawer { case ratio, camera, microphone, pointer, keys, more }
    enum Item: Hashable { case close, area, full, ratio, camera, microphone, sound, pointer, keys, more, gif, video }

    /// 막대 안에서 각 버튼의 자리(왼쪽 위 원점). 이름표와 팝업을 버튼에 맞춰 띄울 때 쓴다.
    var frames: [Item: CGRect] = [:]
    /// 팝업이 떠 있는 자리(팝업 뷰 안, 왼쪽 위 원점).
    var popupFrame = CGRect.zero
    /// 팝업 뷰 안에서 막대가 차지하는 가로 자리와 팝업이 막대 위에 뜨는지.
    @Published private(set) var popupPlace = PopupPlace(x: 0, width: 0, above: false)
    struct PopupPlace: Equatable { var x: CGFloat, width: CGFloat, above: Bool }

    private let defaults: UserDefaults
    let microphones: [Microphone]
    /// 카메라는 꽂거나 뺄 수 있고 iPhone은 늦게 나타나므로 팝업을 열 때마다 다시 본다.
    @Published private(set) var cameras: [CameraDevice]
    @Published private(set) var refused = false
    private let findCameras: () -> [CameraDevice]
    /// 1초에 담을 장수. 녹화할 화면이 보여 줄 수 있는 만큼만 고르게 한다.
    var rates: [Int] { Pace.choices(hertz) }
    var hertz = 60 { didSet { if hertz != oldValue { objectWillChange.send() } } }
    var rate: Int { get { Pace.fit(Pace.load(defaults), hertz) } set { set(newValue, Pref.recordRate) } }
    @Published private(set) var width = 0
    @Published private(set) var height = 0
    @Published private(set) var isFull = false
    @Published var drawer: Drawer?
    /// 창 하나를 골랐으면 그 창. 크기와 비율 대신 창의 이름을 보여 준다.
    @Published var window: FilmTarget? { didSet { if window != oldValue { icon = window?.icon; } } }
    private(set) var icon: NSImage?
    /// 고른 창의 자리를 영역으로 바꾼다.
    var onArea: () -> Void = {}
    @Published var ratioIndex = 0 { didSet { if ratioIndex != oldValue { onRatio() } } }
    var ratio: CGFloat? { AreaMath.ratios[ratioIndex].value }

    var onRatio: () -> Void = {}
    /// 숫자로 크기를 바꿨을 때. 바꾸지 않은 쪽은 nil.
    var onResize: (_ width: Int?, _ height: Int?) -> Void = { _, _ in }
    var onFull: () -> Void = {}
    var onTyped: () -> Void = {}
    /// 막대를 닫은 뒤 권한을 요청한다. 선택 화면이 권한 창을 가리기 때문이다.
    var onPermission: () -> Void = {}

    init(defaults: UserDefaults = .standard, microphones: [Microphone] = Microphone.all(), cameras: @escaping () -> [CameraDevice] = CameraDevice.all) {
        self.defaults = defaults; self.microphones = microphones; findCameras = cameras; self.cameras = cameras()
        Task { [weak self] in await self?.look() }
    }
    func show(_ r: CGRect, full: Bool) {
        if Int(r.width) != width { width = Int(r.width) }
        if Int(r.height) != height { height = Int(r.height) }
        if full != isFull { isFull = full }
    }
    func place(_ p: PopupPlace) { if p != popupPlace { popupPlace = p } }
    /// 켜 두었지만 권한이 꺼져 있어 담기지 않는 것.
    func blocked(_ i: Item) -> Bool {
        switch i {
        case .camera: camera != nil && shut.contains(i)
        case .microphone: microphone != nil && shut.contains(i)
        case .keys: keys != .off && shut.contains(i)
        default: false
        }
    }
    /// 권한이 꺼져 있는 것. macOS에 묻는 데 한 번에 10ms쯤 걸리므로, 막대를 그릴 때마다 묻지 않고 따로 물어 적어 둔다.
    @Published private var shut: Set<Item> = []
    private var looks = 0, seen = 0
    func look() async {
        looks += 1; let mine = looks
        let now = await Task.detached { () -> Set<Item> in
            var s: Set<Item> = []
            if CameraAccess.denied { s.insert(.camera) }
            if MicAccess.denied { s.insert(.microphone) }
            if !KeyAccess.allowed { s.insert(.keys) }
            return s
        }.value
        // 묻는 일이 겹치면 늦게 물은 답이 이긴다. 먼저 물은 답도 버리지 않는다. 버리면 기다린 쪽이 옛 상태를 보게 된다.
        guard mine > seen else { return }
        seen = mine; if now != shut { shut = now }
    }
    /// 마우스를 올렸을 때 보여 줄 이름과 지금 상태.
    func label(_ i: Item) -> String { blocked(i) ? L("\(i == .camera ? L("카메라") : i == .microphone ? L("마이크") : L("입력 모니터링")) 권한이 꺼져 있어 담기지 않음") : state(i) }
    private func state(_ i: Item) -> String {
        switch i {
        case .close: L("취소  Esc")
        case .area: L("창을 따라가지 않고 이 자리를 녹화")
        case .full: isFull ? L("원래 크기로") : L("전체 화면")
        case .ratio: L("비율: \(AreaMath.ratios[ratioIndex].name)")
        case .camera: camera.map { id in L("내 모습: \(cameras.first { $0.id == id }?.name ?? "")") } ?? L("내 모습 끔")
        case .microphone:
            switch microphone {
            case nil: L("마이크 끔")
            case "": L("마이크: 시스템 기본")
            case let id?: L("마이크: \(microphones.first { $0.id == id }?.name ?? "")")
            }
        case .sound: systemAudio ? L("컴퓨터 소리 켬") : L("컴퓨터 소리 끔")
        case .pointer: L("포인터 강조: \(pointer.mode.title)")
        case .keys: [L("키 표시 끔"), L("키 표시: 단축키만"), L("키 표시: 모든 키")][keys == .off ? 0 : keys == .shortcuts ? 1 : 2]
        case .more: L("녹화 옵션")
        case .gif: L("GIF로 녹화 (소리 없음)  ⌥↩")
        case .video: L("동영상 녹화  ↩")
        }
    }
    func toggle(_ d: Drawer) {
        if d == .camera, drawer != d { let now = findCameras(); if now != cameras { cameras = now }; refused = CameraAccess.denied }
        drawer = drawer == d ? nil : d
    }

    private func set(_ value: Any?, _ key: String) { objectWillChange.send(); defaults.set(value, forKey: key) }
    var systemAudio: Bool { get { defaults.bool(forKey: Pref.systemAudio) } set { set(newValue, Pref.systemAudio) } }
    var pointer: PointerStyle { get { .load(defaults) } set { objectWillChange.send(); newValue.save(defaults) } }
    var dim: Bool { get { defaults.bool(forKey: Pref.recordDim) } set { set(newValue, Pref.recordDim) } }
    var countdown: Int { get { defaults.integer(forKey: Pref.recordCountdown) } set { set(newValue, Pref.recordCountdown) } }
    var keys: RecordOptions.Keys {
        get { .init(rawValue: defaults.string(forKey: Pref.recordKeys) ?? "") ?? .off }
        set { set(newValue.rawValue, Pref.recordKeys) }
    }
    /// 권한 창이 선택 화면에 가리지 않게 잠깐 내려 둔다.
    var onLower: (Bool) -> Void = { _ in }
    /// 막대를 닫고 카메라 권한을 켜는 곳을 연다.
    var onCameraSettings: () -> Void = {}
    var onMicSettings: () -> Void = {}
    /// 고른 카메라. 안 쓰면 nil. 전에 고른 카메라가 빠져 있으면 있는 것을 쓴다.
    var camera: String? {
        guard defaults.bool(forKey: Pref.camera) else { return nil }
        let id = defaults.string(forKey: Pref.cameraID)
        return (cameras.first { $0.id == id } ?? cameras.first)?.id
    }
    var mirror: Bool { get { FaceCam.mirrored(defaults) } set { set(newValue, Pref.cameraMirror) } }
    /// 처음 고를 때 카메라를 써도 되는지 묻는다. 허락하지 않으면 켜지 않는다.
    func pick(camera id: String?) async {
        guard let id else { set(false, Pref.camera); return }
        if !CameraAccess.allowed {
            onLower(true)
            let ok = await CameraAccess.request()
            onLower(false)
            guard ok else { refused = true; return }
        }
        refused = false
        await look()
        defaults.set(id, forKey: Pref.cameraID); set(true, Pref.camera); drawer = nil
    }
    /// 고른 마이크. 안 쓰면 nil, 시스템 기본은 "". 전에 고른 마이크가 빠져 있으면 기본으로 돌아간다.
    var microphone: String? {
        get {
            guard defaults.bool(forKey: Pref.microphone) else { return nil }
            let id = defaults.string(forKey: Pref.microphoneID) ?? ""
            return microphones.contains { $0.id == id } ? id : ""
        }
        set {
            objectWillChange.send()
            defaults.set(newValue != nil, forKey: Pref.microphone)
            if let newValue { defaults.set(newValue, forKey: Pref.microphoneID) }
        }
    }
}

/// 녹화할 영역 아래에 붙는 막대. 위는 영역, 가운데는 소리와 표시, 아래는 시작 버튼이다. 크기가 변하지 않으며, 고를 것이 여럿이면 팝업을 따로 띄운다.
struct RecordBar: View {
    @ObservedObject var model: RecordBarModel
    let run: (AreaAction) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                if let w = model.window { window(w) } else {
                    field(L("너비"), model.width) { model.onResize($0, nil) }
                    Text("×").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
                    field(L("높이"), model.height) { model.onResize(nil, $0) }
                    icon(.full, model.isFull ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", on: model.isFull) { model.onFull() }
                    icon(.ratio, "aspectratio", text: model.ratioIndex == 0 ? nil : AreaMath.ratios[model.ratioIndex].name, on: model.ratioIndex != 0, open: .ratio) { model.toggle(.ratio) }
                }
                Spacer(minLength: 0)
                icon(.more, "gearshape.fill", on: false, open: .more) { model.toggle(.more) }
                icon(.close, "xmark", on: false, action: cancel)
            }
            HStack(spacing: 4) {
                icon(.camera, model.camera == nil || model.blocked(.camera) ? "video.slash.fill" : "video.fill", on: model.camera != nil, open: .camera, wide: true) { model.toggle(.camera) }
                if #available(macOS 15, *) {
                    icon(.microphone, model.microphone == nil || model.blocked(.microphone) ? "mic.slash.fill" : "mic.fill", on: model.microphone != nil, open: .microphone, wide: true) { model.toggle(.microphone) }
                }
                icon(.sound, model.systemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill", on: model.systemAudio, wide: true) { model.systemAudio.toggle() }
                icon(.pointer, "cursorarrow.click.2", on: model.pointer.mode != .off, open: .pointer, wide: true) { model.toggle(.pointer) }
                icon(.keys, "command", on: model.keys != .off, open: .keys, wide: true) { model.toggle(.keys) }
            }
            .padding(3).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 8) {
                start(.gif, L("GIF 녹화"), .white.opacity(0.14)) { run(.recordGIF) }
                start(.video, L("동영상 녹화"), Color(red: 0.87, green: 0.23, blue: 0.21)) { run(.record) }
            }
        }
        .frame(width: 316)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .padding(10)
        .coordinateSpace(.named("bar"))
        .fixedSize()
        .modifier(FloatingSurface(radius: 16, shadow: false))
    }

    /// 고른 창의 이름. 긴 이름은 줄이고 단추는 줄이지 않는다.
    @ViewBuilder private func window(_ w: FilmTarget) -> some View {
        if let i = model.icon { Image(nsImage: i).resizable().frame(width: 22, height: 22).accessibilityHidden(true) }
        Text(w.name).lineLimit(1).truncationMode(.tail).padding(.leading, 3).padding(.trailing, 6).layoutPriority(-1)
        Button { model.onArea() } label: {
            HStack(spacing: 5) { Image(systemName: "rectangle.dashed").font(.system(size: 11, weight: .semibold)); Text("영역으로").font(.system(size: 12, weight: .semibold)) }
                .fixedSize().padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0.12)).accessibilityLabel(model.label(.area))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("bar")) } action: { model.frames[.area] = $0 }
        .onDisappear { model.frames[.area] = nil }
    }
    private func field(_ name: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField(name, value: Binding(get: { value }, set: { if $0 != value { set($0) } }), format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden().font(.system(size: 12, weight: .medium))
            .frame(width: 46, height: 28).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit { model.onTyped() }.accessibilityLabel(name)
    }
    /// 켜 두었지만 권한이 없어 담기지 않는 것의 색.
    static let apricot = Color(red: 1, green: 0.72, blue: 0.3)
    /// 켜지면 밝은 배경과 흰 아이콘, 꺼지면 흐린 아이콘, 권한이 막으면 살구색. 팝업이 열리는 버튼에는 작은 화살표가 붙는다.
    private func icon(_ item: RecordBarModel.Item, _ symbol: String, text: String? = nil, on: Bool, open: RecordBarModel.Drawer? = nil,
                      wide: Bool = false, action: @escaping () -> Void) -> some View {
        let opened = open != nil && model.drawer == open, shut = model.blocked(item)
        return Button(action: action) {
            HStack(spacing: 3) {
                Group {
                    if let text { Text(text).font(.system(size: 11, weight: .bold)).monospacedDigit() }
                    else { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
                }.foregroundStyle(shut ? Self.apricot : .white.opacity(on || opened ? 1 : 0.6)).frame(width: open == .ratio ? 28 : 20)
                if open != nil {
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .black)).opacity(0.55).rotationEffect(.degrees(opened ? 180 : 0))
                }
            }
            .foregroundStyle(.white.opacity(on || opened ? 1 : 0.6))
            .padding(.horizontal, 5).frame(maxWidth: wide ? .infinity : nil).frame(height: wide ? 34 : 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: opened ? 0.26 : on ? 0.16 : 0, tint: shut ? Self.apricot : .white))
        .animation(.easeOut(duration: 0.18), value: opened)
        .animation(.easeOut(duration: 0.18), value: shut)
        .animation(.easeOut(duration: 0.18), value: on)
        .accessibilityLabel(model.label(item)).accessibilityAddTraits(on ? .isSelected : [])
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("bar")) } action: { model.frames[item] = $0 }
        .onDisappear { model.frames[item] = nil }
    }
    private func start(_ item: RecordBarModel.Item, _ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity).frame(height: 36).background(color, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0))
        .accessibilityLabel(model.label(item))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("bar")) } action: { model.frames[item] = $0 }
        .onDisappear { model.frames[item] = nil }
    }
}

/// 앱이 앞에 있지 않아도 마우스가 올라왔는지 알려 준다. drags면 끌어서 창을 옮길 수 있다.
struct HoverSensor: NSViewRepresentable {
    var drags = false
    let change: (Bool) -> Void
    init(drags: Bool = false, change: @escaping (Bool) -> Void) { self.drags = drags; self.change = change }
    func makeNSView(context: Context) -> Sensor { let v = Sensor(); v.drags = drags; v.change = change; return v }
    func updateNSView(_ v: Sensor, context: Context) { v.change = change }
    final class Sensor: NSView {
        var drags = false, change: (Bool) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { change(true); if drags { NSCursor.openHand.set() } }
        override func mouseExited(with event: NSEvent) { change(false); if drags { NSCursor.arrow.set() } }
        override func hitTest(_ point: NSPoint) -> NSView? { drags ? super.hitTest(point) : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.set()
            window?.performDrag(with: event)
            NSCursor.openHand.set()
        }
    }
}

/// 마우스를 올리면 밝아지고 누르면 살짝 줄어든다.
struct BarButtonStyle: ButtonStyle {
    let fill: Double
    var tint = Color.white
    var hover: (Bool) -> Void = { _ in }
    func makeBody(configuration: Configuration) -> some View { Look(style: self, configuration: configuration) }
    private struct Look: View {
        let style: BarButtonStyle, configuration: Configuration
        @LocalState private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.35)
                .background(style.tint.opacity(max(style.fill, hovering && enabled ? 0.1 : 0)), in: RoundedRectangle(cornerRadius: 8))
                .brightness(hovering ? 0.05 : 0)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .background(HoverSensor { hovering = $0; style.hover($0) })
        }
    }
}

/// 버튼에서 펼쳐지는 팝업. 다른 버튼을 누르면 닫혔다 열리지 않고 그 자리로 옮겨 가며 크기가 바뀐다.
struct RecordPopup: View {
    static let height: CGFloat = 256
    @ObservedObject var model: RecordBarModel
    @Still private var still
    @LocalState private var allowed = KeyAccess.allowed
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { area in
            let above = model.popupPlace.above
            ZStack(alignment: above ? .bottomLeading : .topLeading) {
                Color.clear
                if let d = model.drawer {
                    let (item, width) = Self.shape(d)
                    let middle = model.popupPlace.x + (model.frames[item]?.midX ?? 0)
                    // 버튼 가운데에 맞추되 막대의 양 끝을 넘지 않는다.
                    let left = model.popupPlace.x, x = min(max(middle - width / 2, left), left + max(0, model.popupPlace.width - width))
                    // 내용만 바뀌고 상자는 그대로 남아야 자리와 크기가 이어서 움직인다.
                    ZStack(alignment: .topLeading) { content(d).id(d).transition(Self.swap) }
                        .padding(12).frame(width: width, alignment: .leading)
                        .modifier(FloatingSurface(radius: 14))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("popup")) } action: { model.popupFrame = $0 }
                        .offset(x: x)
                        .transition(still ? .opacity : .scale(scale: 0.9, anchor: UnitPoint(x: middle / width, y: above ? 1 : 0)).combined(with: .opacity))
                }
            }
            .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.26), value: model.drawer)
            .animation(.snappy(duration: 0.22), value: model.keys)
            .animation(.snappy(duration: 0.22), value: allowed)
            .animation(.snappy(duration: 0.22), value: model.pointer)
            .animation(.snappy(duration: 0.22), value: model.refused)
            // 설정에서 권한을 켜면 안내가 바로 사라지게 한다.
            .onReceive(tick) { _ in if model.drawer != nil { Task { await model.look() } }; if model.drawer == .keys, allowed != KeyAccess.allowed { allowed.toggle() } }
        }
        .coordinateSpace(.named("popup"))
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    /// 앞 내용이 먼저 사라진 뒤 새 내용이 나와 글자가 겹치지 않게 한다.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.07)),
                                                       removal: .opacity.animation(.easeOut(duration: 0.07)))
    static func shape(_ d: RecordBarModel.Drawer) -> (RecordBarModel.Item, CGFloat) {
        switch d {
        case .ratio: (.ratio, 250)
        case .camera: (.camera, 250)
        case .microphone: (.microphone, 250)
        case .pointer: (.pointer, 250)
        case .keys: (.keys, 230)
        case .more: (.more, 260)
        }
    }
    @ViewBuilder private func content(_ d: RecordBarModel.Drawer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch d {
            case .ratio:
                title(L("비율"))
                segments(AreaMath.ratios.map(\.name), model.ratioIndex) { model.ratioIndex = $0; model.drawer = nil }
            case .camera:
                title(L("내 모습"))
                if model.cameras.count > 4 { ScrollView { cameras }.frame(height: 135) } else { cameras }
                if model.refused {
                    note(L("카메라 권한이 꺼져 있습니다. 시스템 설정에서 Peeko를 켜면 내 모습을 함께 찍을 수 있습니다."))
                    leave(L("닫고 시스템 설정 열기…"), model.onCameraSettings)
                } else if !model.cameras.isEmpty {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                    Toggle(isOn: Binding(get: { model.mirror }, set: { model.mirror = $0 })) { Text("거울처럼 보기").frame(maxWidth: .infinity, alignment: .leading) }
                        .toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 6)
                }
            case .microphone:
                title(L("마이크"))
                if model.microphones.count > 5 { ScrollView { microphones }.frame(height: 180) } else { microphones }
                if MicAccess.denied {
                    note(L("마이크 권한이 꺼져 있습니다. 시스템 설정에서 Peeko를 켜면 목소리를 함께 담을 수 있습니다."))
                    leave(L("닫고 시스템 설정 열기…"), model.onMicSettings)
                }
            case .pointer:
                title(L("포인터 강조"))
                segments(PointerStyle.Mode.allCases.map(\.title), model.pointer.mode.rawValue) { model.pointer.mode = .allCases[$0] }
                if model.pointer.mode != .off { looks.transition(.opacity) }
            case .keys:
                title(L("키 표시"))
                segments([L("끔"), L("단축키만"), L("모든 키")], model.keys == .off ? 0 : model.keys == .shortcuts ? 1 : 2) { model.keys = [.off, .shortcuts, .all][$0] }
                if model.keys == .all { note(L("입력한 글자가 영상에 그대로 남습니다.")) }
                if model.keys != .off, !allowed {
                    note(L("입력 모니터링 권한이 필요합니다. ") + KeyAccess.hint)
                    leave(L("닫고 허용하기…"), model.onPermission)
                }
            case .more:
                title(L("카운트다운"))
                segments([L("끔"), L("3초"), L("5초"), L("10초")], [0, 3, 5, 10].firstIndex(of: model.countdown) ?? -1) { model.countdown = [0, 3, 5, 10][$0] }
                title(L("초당 장수")).padding(.top, 4)
                segments(model.rates.map { L("\($0)장") }, model.rates.firstIndex(of: model.rate) ?? -1) { model.rate = model.rates[$0] }
                Toggle(isOn: Binding(get: { model.dim }, set: { model.dim = $0 })) { Text("영역 밖 어둡게").frame(maxWidth: .infinity, alignment: .leading) }
                    .toggleStyle(.switch).controlSize(.mini).padding(.top, 2)
            }
        }
    }
    /// 막대를 닫고 권한을 켜러 간다. 막대의 녹화 단추처럼 폭을 채운다. macOS 기본 단추는 라이트 모드에서 흰 바탕에 흰 글자가 된다.
    private func leave(_ name: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(name).font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0.16))
    }
    /// 모양과 색, 크기. 고른 색이 모양 그림에도 바로 입혀진다.
    private var looks: some View {
        let now = model.pointer
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                ForEach(PointerStyle.Shape.allCases, id: \.self) { s in
                    Button { model.pointer.shape = s } label: { PointerThumb(shape: s, tint: now.tint, mode: now.mode, zoom: 0.62).frame(maxWidth: .infinity).frame(height: 42).clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: s == now.shape ? 0.24 : 0)).accessibilityLabel(s.title).accessibilityAddTraits(s == now.shape ? .isSelected : [])
                }
            }.padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            PointerTints(selected: now.tint, ring: .white) { model.pointer.tint = $0 }.frame(maxWidth: .infinity)
            segments(PointerStyle.Size.allCases.map(\.title), PointerStyle.Size.allCases.firstIndex(of: now.size)!) { model.pointer.size = .allCases[$0] }
        }
    }
    private var cameras: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.cameras.isEmpty { note(L("연결된 카메라가 없습니다.")) } else {
                row(L("사용 안 함"), model.camera == nil) { Task { await model.pick(camera: nil) } }
                ForEach(model.cameras) { c in row(c.name, model.camera == c.id, closes: false) { Task { await model.pick(camera: c.id) } } }
            }
        }
    }
    private var microphones: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(L("사용 안 함"), model.microphone == nil) { model.microphone = nil }
            row(L("시스템 기본"), model.microphone == "") { model.microphone = "" }
            ForEach(model.microphones) { m in row(m.name, model.microphone == m.id) { model.microphone = m.id } }
        }
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.55)) }
    private func note(_ s: String) -> some View { Text(s).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true) }
    private func segments(_ names: [String], _ selected: Int, _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(names.indices, id: \.self) { i in
                Button { pick(i) } label: { Text(names[i]).lineLimit(1).frame(maxWidth: .infinity).frame(height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: i == selected ? 0.24 : 0)).accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
        .padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .animation(.easeOut(duration: 0.15), value: selected)
    }
    private func row(_ name: String, _ on: Bool, closes: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { action(); if closes { model.drawer = nil } } label: {
            HStack(spacing: 7) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(on ? 1 : 0).accessibilityHidden(true)
                Text(name).lineLimit(1).truncationMode(.middle)
            }.padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading).frame(height: 27).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 팝업이 보이는 자리만 클릭을 받고 나머지는 아래로 넘긴다.
final class RecordPopupHost: NSHostingView<RecordPopup> {
    private let model: RecordBarModel
    init(model: RecordBarModel) { self.model = model; super.init(rootView: RecordPopup(model: model)) }
    required init?(coder: NSCoder) { fatalError() }
    required init(rootView: RecordPopup) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func covers(_ p: NSPoint) -> Bool {
        guard model.drawer != nil else { return false }
        let q = convert(p, from: superview)
        return model.popupFrame.contains(isFlipped ? q : NSPoint(x: q.x, y: bounds.height - q.y))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { covers(point) ? super.hitTest(point) : nil }
}
