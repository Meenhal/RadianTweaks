import Foundation

@objc(RTAction) final class Action: NSObject {
    /// Fills in one of Radian's optional closures. Swift stores those in its own way, so C can't.
    @objc static func put(_ action: @escaping () -> Void, at value: UnsafeMutableRawPointer) {
        value.assumingMemoryBound(to: (() -> Void)?.self).pointee = action
    }
}
