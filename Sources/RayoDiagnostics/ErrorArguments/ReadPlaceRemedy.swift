/// How code can change a place that `unsafe` or a branch only reads, which an error about the change ends with.
public enum ReadPlaceRemedy: Sendable, Hashable, CustomStringConvertible {
    /// An `unsafe` block around the whole statement, an assignment.
    case unsafeStatement
    /// An `unsafe` block around the call that changes the place, or around the whole statement.
    case unsafeCall
    /// No `unsafe`, since the change needs none there.
    case withoutUnsafe
    /// The change inside the block that names the place, after the statements it runs first.
    case insideBlock
    /// The change inside the branch that names the place.
    case insideBranch

    public var description: String {
        switch self {
        case .unsafeStatement:
            "put the whole statement in 'unsafe { … }' instead"
        case .unsafeCall:
            "put the whole call or statement in 'unsafe { … }' instead"
        case .withoutUnsafe:
            "leave the 'unsafe' out"
        case .insideBlock:
            "change it inside the block instead"
        case .insideBranch:
            "change it inside the branch instead"
        }
    }
}
