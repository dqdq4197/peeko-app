import AppKit
import Carbon.HIToolbox

/// macOS의 스크린샷 단축키. 읽기는 공개 기능이지만 끄는 공개 기능이 없어, 끈 뒤에는 반드시 다시 읽어 확인한다.
struct SystemKeys {
    /// 지금 켜져 있는 macOS 단축키가 이 키를 쓰는지.
    var uses: (KeyCombo) -> Bool
    var turn: (_ id: Int, _ on: Bool) -> Void

    static let live = SystemKeys(uses: { combo in
        var out: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&out) == noErr, let all = out?.takeRetainedValue() as? [[String: Any]] else { return false }
        return all.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true && ($0[kHISymbolicHotKeyCode as String] as? Int) == combo.code
                && ($0[kHISymbolicHotKeyModifiers as String] as? Int) == Int(combo.carbonModifiers)
        }
    }, turn: { id, on in
        // 설정에 저장해 다시 로그인해도 유지하고, 지금 로그인에도 바로 적용한다.
        let domain = "com.apple.symbolichotkeys" as CFString, name = "AppleSymbolicHotKeys" as CFString
        if let target = KeySetup.targets.first(where: { $0.system == id }) {
            var all = CFPreferencesCopyAppValue(name, domain) as? [String: Any] ?? [:]
            var one = all["\(id)"] as? [String: Any] ?? ["value": ["type": "standard", "parameters": [target.character, target.combo.code, Int(target.combo.modifiers.rawValue)]] as [String: Any]]
            one["enabled"] = on
            all["\(id)"] = one
            CFPreferencesSetAppValue(name, all as CFDictionary, domain)
            CFPreferencesAppSynchronize(domain)
        }
        typealias Set = @convention(c) (Int32, Bool) -> Int32
        if let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY), let f = dlsym(lib, "CGSSetSymbolicHotKeyEnabled") {
            _ = unsafeBitCast(f, to: Set.self)(Int32(id), on)
        }
    })
}

/// Peeko를 기본 스크린샷 도구로 쓰도록 단축키를 넘겨받고, 원하면 원래대로 돌려놓는다.
@MainActor
final class KeySetup: ObservableObject {
    struct Target { let id: String, title: String, combo: KeyCombo, system: Int, character: Int }
    nonisolated static let targets = [
        Target(id: "capture-fullscreen", title: L("전체 화면 캡처"), combo: KeyCombo(kVK_ANSI_3, [.command, .shift]), system: 28, character: 51),
        Target(id: "capture-area", title: L("영역 캡처"), combo: KeyCombo(kVK_ANSI_4, [.command, .shift]), system: 30, character: 52),
        Target(id: "capture-adjust", title: L("영역 조절, 녹화"), combo: KeyCombo(kVK_ANSI_5, [.command, .shift]), system: 184, character: 53),
    ]
    enum State { case off, manual, on }
    static let shared = KeySetup(shortcuts: .shared, system: .live, defaults: .standard, rivals: { runningRivals() })

    @Published private(set) var state = State.off
    let shortcuts: Shortcuts
    private let system: SystemKeys, defaults: UserDefaults
    let rivals: () -> [String]
    private let previousKey = "keySetup.previous", offKey = "keySetup.turnedOff"

    init(shortcuts: Shortcuts, system: SystemKeys, defaults: UserDefaults, rivals: @escaping () -> [String]) {
        self.shortcuts = shortcuts; self.system = system; self.defaults = defaults; self.rivals = rivals
        if defaults.dictionary(forKey: previousKey) != nil { state = .on }
        else if defaults.array(forKey: offKey) != nil { restore() }   // 끄다가 만 상태로 남기지 않는다
    }
    /// 아직 macOS가 쓰고 있는 것.
    var conflicts: [Target] { Self.targets.filter { system.uses($0.combo) } }
    /// 이미 다른 명령에 직접 지정해 둔 키는 건드리지 않는다.
    private func free(_ t: Target) -> Bool { !shortcuts.combos.contains { $0.key != t.id && $0.value == t.combo } }
    func assigned(_ t: Target) -> Bool { shortcuts.combos[t.id] == t.combo }

    /// 사용자가 수락했을 때만 부른다.
    func accept() {
        guard state != .on else { return }
        var off = defaults.array(forKey: offKey) as? [Int] ?? []
        for t in conflicts where free(t) {
            // 도중에 앱이 꺼져도 되돌릴 수 있게 먼저 적는다.
            if !off.contains(t.system) { off.append(t.system); defaults.set(off, forKey: offKey) }
            system.turn(t.system, false)
        }
        finish()
    }
    /// 직접 끄기를 기다리는 동안 주기적으로 부른다.
    func check() { if state == .manual { finish() } }
    private func finish() {
        guard conflicts.filter(free).isEmpty else { state = .manual; return }
        var previous: [String: String] = [:]
        for t in Self.targets where free(t) { previous[t.id] = shortcuts.stored(t.id) ?? "" }
        defaults.set(previous, forKey: previousKey)
        for t in Self.targets where previous[t.id] != nil { _ = shortcuts.set(t.id, t.combo) }
        state = .on
    }
    /// 우리가 끈 macOS 단축키만 다시 켜고, 그 뒤에 직접 바꾼 단축키는 그대로 둔다.
    func restore() {
        let previous = defaults.dictionary(forKey: previousKey) as? [String: String] ?? [:]
        shortcuts.restore(previous.filter { id, _ in Self.targets.contains { $0.id == id && assigned($0) } })
        for id in defaults.array(forKey: offKey) as? [Int] ?? [] { system.turn(id, true) }
        defaults.removeObject(forKey: previousKey)
        defaults.removeObject(forKey: offKey)
        state = .off
    }

    /// 우리가 꺼 둔 macOS 단축키가 있는지. 앱을 지우기 전에 되돌려야 한다.
    var holds: Bool { !(defaults.array(forKey: offKey) ?? []).isEmpty }
    /// 지금 이 명령의 기본값. 넘겨받은 것은 macOS의 키가 기본값이다.
    private func base(_ id: String) -> KeyCombo? {
        if state == .on, defaults.dictionary(forKey: previousKey)?[id] != nil, let t = Self.targets.first(where: { $0.id == id }) { return t.combo }
        return shortcuts.standard(id)
    }
    /// 직접 바꾼 단축키인지.
    func changed(_ id: String) -> Bool { shortcuts.stored(id) != nil && shortcuts.combos[id] != base(id) }
    /// 이 명령만 기본값으로 돌린다. 그 키를 다른 명령이 쓰고 있으면 바꾸지 않는다.
    func revert(_ id: String) -> Shortcuts.Problem? {
        let b = base(id)
        if let p = shortcuts.set(id, b) { return p }
        if b == shortcuts.standard(id) { shortcuts.forget(id) }
        return nil
    }

    /// 켜져 있는 다른 캡처 앱. 단축키가 겹쳐도 등록이 성공해서 앱 이름으로 알려 주는 수밖에 없다.
    static func runningRivals() -> [String] {
        let known = ["pl.maketheweb.cleanshotx", "cc.ffitch.shottr", "com.techsmith.snagit", "com.xnipapp.xnip", "com.monosnap.monosnap", "com.skillbrains.lightshot"]
        return NSWorkspace.shared.runningApplications.filter { a in known.contains { a.bundleIdentifier?.lowercased() == $0 } }.compactMap(\.localizedName)
    }
    static func openKeyboardSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }
}
