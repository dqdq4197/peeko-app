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
    enum Drawer { case ratio, microphone, keys, more }

    private let defaults: UserDefaults
    let microphones: [Microphone]
    @Published private(set) var width = 0
    @Published private(set) var height = 0
    @Published private(set) var isFull = false
    @Published var drawer: Drawer?
    @Published var ratioIndex = 0 { didSet { if ratioIndex != oldValue { onRatio() } } }
    var ratio: CGFloat? { AreaMath.ratios[ratioIndex].value }

    var onRatio: () -> Void = {}
    /// 숫자로 크기를 바꿨을 때. 바꾸지 않은 쪽은 nil.
    var onResize: (_ width: Int?, _ height: Int?) -> Void = { _, _ in }
    var onFull: () -> Void = {}
    var onTyped: () -> Void = {}
    /// 막대를 닫은 뒤 권한을 요청한다. 선택 화면이 권한 창을 가리기 때문이다.
    var onPermission: () -> Void = {}

    init(defaults: UserDefaults = .standard, microphones: [Microphone] = Microphone.all()) {
        self.defaults = defaults; self.microphones = microphones
    }
    func show(_ r: CGRect, full: Bool) {
        if Int(r.width) != width { width = Int(r.width) }
        if Int(r.height) != height { height = Int(r.height) }
        if full != isFull { isFull = full }
    }
    func toggle(_ d: Drawer) { drawer = drawer == d ? nil : d }

    private func set(_ value: Any?, _ key: String) { objectWillChange.send(); defaults.set(value, forKey: key) }
    var systemAudio: Bool { get { defaults.bool(forKey: Pref.systemAudio) } set { set(newValue, Pref.systemAudio) } }
    var clicks: Bool { get { defaults.bool(forKey: Pref.recordClicks) } set { set(newValue, Pref.recordClicks) } }
    var dim: Bool { get { defaults.bool(forKey: Pref.recordDim) } set { set(newValue, Pref.recordDim) } }
    var countdown: Int { get { defaults.integer(forKey: Pref.recordCountdown) } set { set(newValue, Pref.recordCountdown) } }
    var keys: RecordOptions.Keys {
        get { .init(rawValue: defaults.string(forKey: Pref.recordKeys) ?? "") ?? .off }
        set { set(newValue.rawValue, Pref.recordKeys) }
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

/// 녹화할 영역 아래에 붙는 막대. 크기와 소리, 표시할 것을 정하고 바로 녹화를 시작한다.
struct RecordBar: View {
    @ObservedObject var model: RecordBarModel
    let run: (AreaAction) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                field("너비", model.width) { model.onResize($0, nil) }
                Text("×").foregroundStyle(.secondary)
                field("높이", model.height) { model.onResize(nil, $0) }
                tile("전체 화면", "arrow.up.left.and.arrow.down.right", on: model.isFull) { model.onFull() }
                tile(model.ratioIndex == 0 ? "비율" : AreaMath.ratios[model.ratioIndex].name, "aspectratio", on: model.ratioIndex != 0, open: .ratio) { model.toggle(.ratio) }
                tile("더 보기", "slider.horizontal.3", on: false, open: .more) { model.toggle(.more) }
            }
            HStack(spacing: 8) {
                if #available(macOS 15, *) {
                    tile("마이크", model.microphone == nil ? "mic.slash" : "mic.fill", on: model.microphone != nil, open: .microphone) { model.toggle(.microphone) }
                }
                tile("컴퓨터 소리", model.systemAudio ? "speaker.wave.2.fill" : "speaker.slash", on: model.systemAudio) { model.systemAudio.toggle() }
                tile("클릭 강조", "cursorarrow.click.2", on: model.clicks) { model.clicks.toggle() }
                tile("키 표시", "keyboard", on: model.keys != .off, open: .keys) { model.toggle(.keys) }
            }
            if let d = model.drawer { drawer(d) }
            HStack(spacing: 8) {
                start("동영상 녹화", "record.circle", "↩", main: true) { run(.record) }
                start("GIF 녹화", "photo.stack", "⌥↩", main: false) { run(.recordGIF) }.help("소리 없이 녹화해서 GIF로 만듭니다")
                Button(action: cancel) {
                    Image(systemName: "xmark").frame(width: 32, height: 32).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).help("취소 (Esc)").accessibilityLabel("취소")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(12)
        .background(Color(white: 0.13).opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func drawer(_ d: RecordBarModel.Drawer) -> some View {
        Group {
            switch d {
            case .ratio:
                HStack(spacing: 3) { ForEach(AreaMath.ratios.indices, id: \.self) { i in chip(AreaMath.ratios[i].name, model.ratioIndex == i) { model.ratioIndex = i } } }
            case .microphone:
                VStack(alignment: .leading, spacing: 2) {
                    row("마이크 안 씀", model.microphone == nil) { model.microphone = nil }
                    row("시스템 기본 마이크", model.microphone == "") { model.microphone = "" }
                    ForEach(model.microphones) { m in row(m.name, model.microphone == m.id) { model.microphone = m.id } }
                }
            case .keys:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 3) {
                        chip("안 함", model.keys == .off) { model.keys = .off }
                        chip("단축키만", model.keys == .shortcuts) { model.keys = .shortcuts }
                        chip("모든 키", model.keys == .all) { model.keys = .all }
                    }
                    if model.keys == .all { Text("입력한 글자가 영상에 그대로 남습니다.").foregroundStyle(.secondary) }
                    if model.keys != .off, !KeyAccess.allowed {
                        HStack {
                            Text("손쉬운 사용 권한이 필요합니다.").foregroundStyle(.secondary)
                            chip("닫고 권한 요청…", true, model.onPermission)
                        }
                    }
                }
            case .more:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 3) {
                        Text("카운트다운").foregroundStyle(.secondary).padding(.trailing, 4)
                        ForEach([0, 3, 5, 10], id: \.self) { s in chip(s == 0 ? "안 함" : "\(s)초", model.countdown == s) { model.countdown = s } }
                    }
                    HStack(spacing: 3) {
                        Text("영역 밖 어둡게").foregroundStyle(.secondary).padding(.trailing, 4)
                        chip("켬", model.dim) { model.dim = true }
                        chip("끔", !model.dim) { model.dim = false }
                    }
                }
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
    private func field(_ name: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField(name, value: Binding(get: { value }, set: { if $0 != value { set($0) } }), format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden()
            .frame(width: 52, height: 28).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit { model.onTyped() }.help("\(name) (포인트)").accessibilityLabel(name)
    }
    private func tile(_ title: String, _ symbol: String, on: Bool, open: RecordBarModel.Drawer? = nil, _ action: @escaping () -> Void) -> some View {
        let opened = open != nil && model.drawer == open
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).frame(width: 16)
                Text(title).fixedSize()
                if open != nil { Image(systemName: opened ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.7) }
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(on ? Color.accentColor.opacity(0.85) : .white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(opened ? 0.7 : 0)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func chip(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).padding(.horizontal, 7).padding(.vertical, 4)
                .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func row(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").opacity(on ? 1 : 0).accessibilityHidden(true)
                Text(title).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: 320, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func start(_ title: String, _ symbol: String, _ key: String, main: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                Text(key).opacity(0.6)
            }
            .frame(maxWidth: .infinity).frame(height: 32)
            .background(main ? Color.red.opacity(0.85) : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
