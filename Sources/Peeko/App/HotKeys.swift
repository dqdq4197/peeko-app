import AppKit
import Carbon.HIToolbox

/// 단축키 하나. 자판 위치로 기억해 입력 언어와 상관없이 동작한다.
struct KeyCombo: Equatable {
    var code: Int
    var modifiers: NSEvent.ModifierFlags
    static let usable: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    init(_ code: Int, _ modifiers: NSEvent.ModifierFlags = [.control, .shift]) {
        self.code = code
        self.modifiers = modifiers.intersection(Self.usable)
    }
    /// "4,393216" 형식.
    init?(stored: String) {
        let p = stored.split(separator: ",").compactMap { Int($0) }
        guard p.count == 2, p[1] >= 0 else { return nil }
        self.init(p[0], NSEvent.ModifierFlags(rawValue: UInt(p[1])))
    }
    var stored: String { "\(code),\(modifiers.rawValue)" }

    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                       kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private static let names = [kVK_Space: "Space", kVK_Return: "↩", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                                kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
                                kVK_ForwardDelete: "⌦", kVK_ANSI_KeypadEnter: "⌤"]
    private var functionIndex: Int? { Self.functionKeys.firstIndex(of: code) }

    /// 글자 입력을 가로채지 않도록 ⌘⌃⌥ 중 하나가 필요하다. 기능 키는 혼자서도 된다.
    var isAllowed: Bool { functionIndex != nil || !modifiers.isDisjoint(with: [.command, .control, .option]) }

    /// ⇧Space, ⇧⇥처럼 글자가 아닌 키를 ⇧와 함께 눌렀는지.
    var isShifted: Bool { modifiers == .shift && Self.names[code] != nil }

    var carbonModifiers: UInt32 {
        var m = 0
        if modifiers.contains(.command) { m |= cmdKey }
        if modifiers.contains(.control) { m |= controlKey }
        if modifiers.contains(.option) { m |= optionKey }
        if modifiers.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }
    var keyName: String {
        if let i = functionIndex { return "F\(i + 1)" }
        return Self.names[code] ?? character.uppercased()
    }
    var title: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + keyName
    }
    /// 키 모양으로 하나씩 그릴 글자.
    var caps: [String] {
        ([(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] as [(NSEvent.ModifierFlags, String)]).filter { modifiers.contains($0.0) }.map(\.1) + [keyName]
    }
    /// 메뉴에 표시할 키.
    var menuKey: String {
        if let i = functionIndex { return String(UnicodeScalar(UInt32(NSF1FunctionKey + i))!) }
        return Self.menuKeys[code] ?? character
    }
    /// 글자가 아닌 키를 메뉴가 알아보는 글자.
    private static let menuKeys: [Int: String] = {
        func f(_ n: Int) -> String { String(UnicodeScalar(UInt32(n))!) }
        return [kVK_Space: " ", kVK_Return: "\r", kVK_Escape: "\u{1b}", kVK_Delete: "\u{8}", kVK_Tab: "\t", kVK_ANSI_KeypadEnter: "\u{3}",
                kVK_LeftArrow: f(NSLeftArrowFunctionKey), kVK_RightArrow: f(NSRightArrowFunctionKey), kVK_UpArrow: f(NSUpArrowFunctionKey), kVK_DownArrow: f(NSDownArrowFunctionKey),
                kVK_Home: f(NSHomeFunctionKey), kVK_End: f(NSEndFunctionKey), kVK_PageUp: f(NSPageUpFunctionKey), kVK_PageDown: f(NSPageDownFunctionKey), kVK_ForwardDelete: f(NSDeleteFunctionKey)]
    }()
    private var character: String {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
        }
        return status == noErr && length > 0 ? String(utf16CodeUnits: chars, count: length).lowercased() : "?"
    }
}

/// 손쉬운 사용 권한 없이 동작하는 전역 단축키.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = [], combos: [KeyCombo] = []
    /// Peeko가 받고 있는 키인지.
    func owns(_ c: KeyCombo) -> Bool {
        combos.contains(c) || escape != nil && c == KeyCombo(kVK_Escape, []) || enter != nil && [KeyCombo(kVK_Return, []), KeyCombo(kVK_ANSI_KeypadEnter, [])].contains(c)
    }

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.shared.pressed(key) } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// 이미 다른 앱이 쓰고 있으면 false.
    func register(_ combo: KeyCombo, _ action: @escaping () -> Void) -> Bool {
        let id = UInt32(actions.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.code), combo.carbonModifiers,
            EventHotKeyID(signature: 0x53465348, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        actions[id] = action
        refs.append(ref); combos.append(combo)
        return true
    }
    /// 잠깐 동안만 어느 앱에서든 Esc를 받는다. 다 쓰면 바로 놓아 주어야 다른 앱의 Esc가 동작한다.
    private(set) var escape: (() -> Void)?
    private var escapeRef: EventHotKeyRef?
    func holdEscape(_ action: @escaping () -> Void) -> Bool {
        releaseEscape()
        guard RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x53465348, id: 0),
                                  GetApplicationEventTarget(), 0, &escapeRef) == noErr else { escapeRef = nil; return false }
        escape = action
        return true
    }
    func releaseEscape() {
        if let escapeRef { UnregisterEventHotKey(escapeRef) }
        escapeRef = nil; escape = nil
    }
    /// Esc와 같은 방식으로 Return을 받는다. 숫자 키패드의 Enter도 함께 받는다.
    private(set) var enter: (() -> Void)?
    private var enterRefs: [EventHotKeyRef] = []
    static let enterID = UInt32.max
    func holdReturn(_ action: @escaping () -> Void) {
        releaseReturn()
        for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(code), 0, EventHotKeyID(signature: 0x53465348, id: Self.enterID), GetApplicationEventTarget(), 0, &ref) == noErr, let ref { enterRefs.append(ref) }
        }
        if !enterRefs.isEmpty { enter = action }
    }
    func releaseReturn() { enterRefs.forEach { UnregisterEventHotKey($0) }; enterRefs = []; enter = nil }
    private func pressed(_ id: UInt32) {
        switch id {
        case 0: escape?()
        case Self.enterID: enter?()
        default: actions[id]?()
        }
    }
    func removeAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; actions = [:]; combos = []
    }
}

/// 명령별 단축키. 사용자가 바꾼 것만 저장한다.
@MainActor
final class Shortcuts: ObservableObject {
    static let shared = Shortcuts(defaults: .standard, register: { HotKeys.shared.register($0, $1) }, removeAll: { HotKeys.shared.removeAll() })

    /// older는 0.30까지 처음부터 켜 두던 키. 그때부터 쓰던 사람에게는 지금도 기본값이다.
    struct Entry { let id: String, title: String, standard: KeyCombo?; var older: KeyCombo? = nil; let run: () -> Void }
    enum Group: CaseIterable {
        case capture, text, record, other
        var name: String { switch self { case .capture: L("캡처"); case .text: L("텍스트"); case .record: L("녹화"); case .other: L("카드, 고정 이미지, 편집") } }
    }
    /// 설정에서 묶어 보여 줄 자리.
    nonisolated static func group(_ id: String) -> Group {
        if id.hasPrefix("capture-text") { return .text }
        if id.hasPrefix("capture-") || id.hasPrefix("scrolling-") { return .capture }
        return id.hasPrefix("record-") ? .record : .other
    }
    enum Problem: Equatable { case needsModifier, usedBy(String) }

    private(set) var entries: [Entry] = []
    @Published private(set) var combos: [String: KeyCombo] = [:]
    /// 등록하지 못한 명령.
    @Published private(set) var blocked: Set<String> = []
    private let defaults: UserDefaults
    private let register: (KeyCombo, @escaping () -> Void) -> Bool
    private let removeAll: () -> Void

    init(defaults: UserDefaults, register: @escaping (KeyCombo, @escaping () -> Void) -> Bool, removeAll: @escaping () -> Void) {
        self.defaults = defaults; self.register = register; self.removeAll = removeAll
    }

    func title(_ id: String) -> String? { entries.first { $0.id == id }?.title }
    func load(_ entries: [Entry]) {
        self.entries = entries
        // 처음 켠 때 한 번 정한다. 쓰던 사람의 단축키는 하나도 바꾸지 않는다.
        if defaults.object(forKey: Pref.keySet) == nil {
            let used = defaults.bool(forKey: Pref.welcomed) || defaults.string(forKey: Pref.permissionIdentity) != nil
            defaults.set(used ? 1 : 2, forKey: Pref.keySet)
        }
        combos = [:]
        for e in entries {
            if let s = defaults.string(forKey: key(e.id)) { combos[e.id] = KeyCombo(stored: s) } // "none"이면 nil
        }
        // 새 버전에서 생긴 기본값이 이미 정해 둔 단축키와 겹치면 사용자가 정한 쪽을 남긴다.
        for e in entries where defaults.string(forKey: key(e.id)) == nil {
            if let c = standard(e.id), !combos.values.contains(c) { combos[e.id] = c }
        }
        apply()
    }
    /// nil을 주면 단축키를 없앤다. 문제가 있으면 바꾸지 않고 이유를 돌려준다.
    func set(_ id: String, _ combo: KeyCombo?) -> Problem? {
        if let combo {
            guard combo.isAllowed else { return .needsModifier }
            if let other = entries.first(where: { $0.id != id && combos[$0.id] == combo }) { return .usedBy(other.title) }
        }
        combos[id] = combo
        defaults.set(combo?.stored ?? "none", forKey: key(id))
        apply()
        return nil
    }
    func reset() {
        entries.forEach { defaults.removeObject(forKey: key($0.id)) }
        load(entries)
    }
    /// 이 사람의 기본값.
    func standard(_ id: String) -> KeyCombo? {
        guard let e = entries.first(where: { $0.id == id }) else { return nil }
        return e.standard ?? (defaults.integer(forKey: Pref.keySet) == 1 ? e.older : nil)
    }
    /// 직접 정해 둔 값을 지워 기본값을 따르게 한다.
    func forget(_ id: String) { defaults.removeObject(forKey: key(id)); load(entries) }
    /// 직접 정해 둔 값. 기본값을 쓰고 있으면 nil.
    func stored(_ id: String) -> String? { defaults.string(forKey: key(id)) }
    /// stored로 읽어 둔 값으로 돌린다. 빈 글자는 기본값이다.
    func restore(_ values: [String: String]) {
        for (id, v) in values { if v.isEmpty { defaults.removeObject(forKey: key(id)) } else { defaults.set(v, forKey: key(id)) } }
        load(entries)
    }
    /// 새 단축키를 입력받는 동안 기존 단축키가 실행되지 않게 한다.
    func suspend() { removeAll() }
    func apply() {
        removeAll()
        blocked = []
        for e in entries { if let c = combos[e.id], !register(c, e.run) { blocked.insert(e.id) } }
    }
    private func key(_ id: String) -> String { "hotkey.\(id)" }
}
