@testable import PeekoCore
import AppKit

/// 점검하는 창이 쓰는 사람의 화면에 뜨지 않게 한다.
///
/// 제목 막대가 있는 창은 화면 밖에 만들어도 macOS가 만들 때와 앞으로 꺼낼 때 화면 안으로 끌어온다. 점검하는 앱에서만 그 일을 막는다.
@MainActor
enum Aside {
    private typealias Make = @convention(c) (Unmanaged<NSWindow>, Selector, NSRect, UInt, UInt, Bool) -> Unmanaged<NSWindow>
    private typealias Hold = @convention(c) (NSWindow, Selector, NSRect, NSScreen?) -> NSRect
    private static var done = false
    nonisolated private static func far(_ r: NSRect) -> Bool { r.minX <= -10000 }

    static func begin() {
        guard !done else { return }
        done = true
        Frames.seen = { $0.screen != nil || far($0.frame) }
        let make = #selector(NSWindow.init(contentRect:styleMask:backing:defer:)), hold = #selector(NSWindow.constrainFrameRect(_:to:))
        guard let a = class_getInstanceMethod(NSWindow.self, make), let b = class_getInstanceMethod(NSWindow.self, hold) else { return }
        let made = unsafeBitCast(method_getImplementation(a), to: Make.self), held = unsafeBitCast(method_getImplementation(b), to: Hold.self)
        let keep: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { w, r, s in far(r) ? r : held(w, hold, r, s) }
        method_setImplementation(b, imp_implementationWithBlock(keep))
        let place: @convention(block) (Unmanaged<NSWindow>, NSRect, UInt, UInt, Bool) -> Unmanaged<NSWindow> = { u, r, style, backing, late in
            let w = made(u, make, r, style, backing, late)
            if far(r) { MainActor.assumeIsolated { w.takeUnretainedValue().setFrameOrigin(r.origin) } }
            return w
        }
        method_setImplementation(a, imp_implementationWithBlock(place))
    }
}
