import Foundation

/// 마우스를 올린 것을 누르기 전에 화면에 비춰 보는 박자. 이미지와 동영상 편집기가 함께 쓴다.
///
/// 고를 것을 아는 사람은 머물지 않고 바로 누른다. 그 사람에게는 아무것도 나오지 않고, 고민하며 머무는 사람에게만 보이게 한다.
@MainActor
final class Glance<Value: Equatable> {
    /// 머물러야 하는 시간과, 옆 칸으로 옮길 때 원래 모습으로 깜빡이지 않게 이어 주는 시간(1/1000초).
    static var dwell: Int { 400 }
    static var linger: Int { 90 }
    private(set) var value: Value?
    /// 마우스가 올라가 있는 것. 아직 비추지 않았을 수 있다.
    private(set) var asked: Value?
    private var wait: Task<Void, Never>?
    private let changed: (Value?) -> Void
    init(_ changed: @escaping (Value?) -> Void = { _ in }) { self.changed = changed }

    func over(_ v: Value?) {
        wait?.cancel(); asked = v
        guard v != value else { return }
        if v != nil, value != nil { set(v); return }
        wait = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(v == nil ? Self.linger : Self.dwell))
            if !Task.isCancelled { self?.set(v) }
        }
    }
    /// 누르거나 패널을 닫으면 바로 끝난다. 기다리던 것도 나오지 않는다.
    func end() { wait?.cancel(); asked = nil; if value != nil { set(nil) } }
    private func set(_ v: Value?) { value = v; changed(v) }
}
