import AppKit
import Carbon.HIToolbox

/// 손쉬운 사용 권한 없이 동작하는 전역 단축키.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.shared.actions[key]?() } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// ⌃⇧ + 키. 이미 다른 앱이 쓰고 있으면 false.
    @discardableResult
    func register(_ keyCode: Int, _ action: @escaping () -> Void) -> Bool {
        let id = UInt32(actions.count + 1)
        actions[id] = action
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | shiftKey),
            EventHotKeyID(signature: 0x53465348, id: id), GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
        return status == noErr
    }
}
