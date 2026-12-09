public import RayoSource

/// A word written before a function's `func` that says what kind of member it declares, such as `static`, and where
/// it is written.
public struct FuncModifier: Sendable {
    public enum Kind: String, Sendable {
        /// `static`, which declares a member of a type that a call reaches through the type, not a value of it.
        case `static`
        /// `mutating`, which declares a method that may change `self`.
        case mutating
        /// `consuming`, which declares a method that takes `self` over, ending the caller's value.
        case consuming
    }

    public var kind: Kind
    public var range: SourceRange
}
