public import RayoSource

/// A function's signature and where its implementation comes from.
public struct FuncDecl: NamedDeclaration {
    /// The modifiers before `func`, in source order.
    public let modifiers: [FuncModifier]
    public let identifier: Identifier
    public var parameters: [Param]
    public var result: TypeExpr?
    public let implementation: FunctionImplementation<Block, Identifier>

    /// Whether the declaration includes the `static` modifier.
    public var isStatic: Bool {
        modifiers.contains { $0.kind == .static }
    }
}

/// A function has a Rayo body or names an external language. Only incomplete declarations allow missing values.
public enum FunctionImplementation<Body: Sendable, Language: Sendable>: Sendable {
    case body(Body)
    case external(language: Language)
}

/// A modifier before `func` and its location in the source.
public struct FuncModifier: SyntaxNode {
    /// The keyword that introduces the modifier.
    public enum Kind: String, Sendable {
        /// The modifier covers `extern(c)`. The function's implementation holds the language identifier.
        case extern

        /// The method belongs to the type.
        case `static`
        /// The method can change `self`.
        case mutating
        /// The method takes ownership of `self`.
        case consuming
    }

    public var kind: Kind
    public var location: SourceLocation
}
