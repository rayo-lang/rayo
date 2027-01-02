/// A declaration that failed to parse, or that can't stand where it does, which was reported.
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
        /// The fields or variables of one line, where none can be declared.
        case misplacedFields
        /// The cases of one line, where none can be declared.
        case misplacedCases
    }

    /// The names that the parser could read, in source order. Only misplaced fields and cases have several.
    public let identifiers: [Identifier]
    public let kind: Kind

    /// The first name, if the parser could read any.
    public var identifier: Identifier? { identifiers.first }

    public var name: String? { identifier?.text }

    init(identifiers: consuming [Identifier], kind: consuming Kind) {
        self.identifiers = identifiers
        self.kind = kind
    }

    init(identifier: consuming Identifier?, kind: consuming Kind) {
        self.init(identifiers: [identifier].compactMap(\.self), kind: kind)
    }
}
