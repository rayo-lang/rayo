public import RayoSource

/// An `extension` declaration, which adds members to a type that is declared elsewhere.
public struct ExtensionDecl: Sendable {
    /// The `extension` keyword, which names the declaration in errors, since it declares no name of its own.
    public let keyword: SourceLocation
    /// The type that the extension adds to, in any form that a type is written in.
    public let type: TypeExpr
    /// The protocols that the header lists, or opts out of, after its `:`, in source order.
    public let conformances: [Conformance]
    /// Declarations in the extension's body, in source order.
    public let members: [Declaration]
}

/// An `extension` declaration that failed to parse, whose syntax error was reported.
public struct FailedExtension: Sendable {
    /// The type that the extension names, or nil where the header doesn't tell which it is.
    public let type: TypeExpr?
    /// The declarations that the parser could read in the extension's body, in source order.
    public let members: [Declaration]
}
