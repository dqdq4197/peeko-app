@testable import PeekoCore
import Foundation

/// 점검에서 쓰는 설정. 이 앱의 메모리에만 있어 사용자의 설정 폴더에 아무것도 남기지 않는다.
///
/// 전에는 설정을 파일 경로로 열었다. macOS가 시스템 전체의 설정을 새로 읽으면(GitHub의 Mac에서 자주 그런다)
/// 경로로 연 것은 그 뒤로 쓴 값이 읽히지 않아, 상관없는 점검이 돌아가며 한 번씩 실패했다(2026-12-29).
final class Box: UserDefaults, @unchecked Sendable {
    private final class Shelf: @unchecked Sendable { let lock = NSLock(); var values: [String: Any] = [:] }
    nonisolated(unsafe) private static var shelves: [String: Shelf] = [:]
    private static let door = NSLock()
    private let name: String, shelf: Shelf

    fileprivate init(name: String) {
        self.name = name
        shelf = Self.door.withLock { let s = Self.shelves[name] ?? Shelf(); Self.shelves[name] = s; return s }
        super.init(suiteName: nil)!
    }
    /// 여러 스레드가 함께 써도 되는 자리에서 하나씩 읽고 쓴다. 없으면 앱이 정해 둔 처음 값을 본다.
    override func object(forKey key: String) -> Any? {
        shelf.lock.withLock { shelf.values[key] } ?? volatileDomain(forName: UserDefaults.registrationDomain)[key]
    }
    override func set(_ value: Any?, forKey key: String) {
        if let value { precondition(PropertyListSerialization.propertyList(value, isValidFor: .binary), "설정에 담을 수 없는 값: \(key)") }
        willChangeValue(forKey: key)
        shelf.lock.withLock { shelf.values[key] = value }
        didChangeValue(forKey: key)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
    override func removeObject(forKey key: String) { set(nil as Any?, forKey: key) }
    override func removePersistentDomain(forName domain: String) {
        precondition(domain == name, "다른 설정을 지우려 함: \(domain)")
        for key in shelf.lock.withLock({ Array(shelf.values.keys) }) { removeObject(forKey: key) }
    }
    override func persistentDomain(forName domain: String) -> [String: Any]? { domain == name ? shelf.lock.withLock { shelf.values } : nil }
    override func dictionaryRepresentation() -> [String: Any] { shelf.lock.withLock { shelf.values } }
    override func synchronize() -> Bool { true }

    // 종류를 정해 읽고 쓰는 것도 모두 위의 둘을 지난다. 글자와 숫자는 macOS와 같게 바꿔 읽는다.
    override func set(_ value: Bool, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Int, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Double, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Float, forKey key: String) { set(value as Any?, forKey: key) }
    override func bool(forKey key: String) -> Bool { let v = object(forKey: key); return (v as? NSNumber)?.boolValue ?? (v as? NSString)?.boolValue ?? false }
    override func integer(forKey key: String) -> Int { let v = object(forKey: key); return (v as? NSNumber)?.intValue ?? (v as? NSString)?.integerValue ?? 0 }
    override func double(forKey key: String) -> Double { let v = object(forKey: key); return (v as? NSNumber)?.doubleValue ?? (v as? NSString)?.doubleValue ?? 0 }
    override func float(forKey key: String) -> Float { Float(double(forKey: key)) }
    override func string(forKey key: String) -> String? { let v = object(forKey: key); return v as? String ?? (v as? NSNumber)?.stringValue }
    override func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
}

extension UserDefaults {
    /// 점검이 쓸 설정을 연다. 같은 이름으로 다시 열면 앞에서 쓴 것이 그대로 있다.
    static func box(_ name: String) -> UserDefaults { Box(name: name) }
}
