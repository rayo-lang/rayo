/// What a call may do through pointers, which the compiler doesn't track.
public struct CallPointers: Hashable, Sendable {
    /// Whether the call may change a place through a pointer, one it is given or one that some code kept before.
    public var mayChangePointees: Bool
    /// Whether the callee may keep the address of a place lent to it once it returns, as `ptr(to:)` gives it back.
    public var mayKeepLentAddresses: Bool

    /// A call that does neither, as of a built-in that takes no address.
    public static let none = CallPointers(mayChangePointees: false, mayKeepLentAddresses: false)

    /// A call of a function whose code the compiler can't see.
    static let any = CallPointers(mayChangePointees: true, mayKeepLentAddresses: true)

    public init(mayChangePointees: consuming Bool, mayKeepLentAddresses: consuming Bool) {
        self.mayChangePointees = mayChangePointees
        self.mayKeepLentAddresses = mayKeepLentAddresses
    }
}
