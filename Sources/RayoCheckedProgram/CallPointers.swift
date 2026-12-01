/// What a call may do through pointers, which the compiler doesn't track.
public struct CallPointers: Hashable, Sendable {
    /// Whether the callee may change a place through a pointer that an argument holds, whole or in a part.
    public var mayChangePointees: Bool
    /// Whether the callee may keep the address of a place lent to it once it returns, as `ptr(to:)` gives it back.
    public var mayKeepLentAddresses: Bool

    /// A call that does neither, as a built-in that takes no address.
    public static let none = CallPointers(mayChangePointees: false, mayKeepLentAddresses: false)

    package init(mayChangePointees: Bool, mayKeepLentAddresses: Bool) {
        self.mayChangePointees = mayChangePointees
        self.mayKeepLentAddresses = mayKeepLentAddresses
    }
}
