/// A declaration that failed to parse, whose syntax error was reported.
public struct FailedDecl: Sendable {
    /// What the declaration would have declared.
    public enum Kind: Sendable {
        /// A function with a body in Rayo.
        case function
        /// A function that another language implements.
        case externalFunction
        /// A type's initializer, which has no name.
        case initializer
        /// A type's `deinit`, which has none either.
        case deinitializer
        /// A struct or an enum.
        case type
        /// An extension of a type, which has no name of its own.
        case `extension`
    }

    /// The name, if the parser could read it.
    public let identifier: Identifier?
    public let kind: Kind

    public var name: String? { identifier?.text }
}
