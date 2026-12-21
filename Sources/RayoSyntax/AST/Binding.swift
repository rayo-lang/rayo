public import RayoSource

/// One name in a local declaration, with an optional type annotation and initializer.
public struct Binding: SyntaxNode, NamedDeclaration {
    public let identifier: Identifier
    public var type: TypeExpr?
    /// The expression that supplies the initial value, if present.
    public var value: Expr?
    public let location: SourceLocation
}

/// The keywords that specify ownership and mutability for local bindings.
public enum LocalBindingKind: Sendable, Hashable {
    /// An immutable local value.
    case `let`
    /// A mutable local value.
    case `var`
    /// A read-only reference to an existing value.
    case refLet
    /// A reference that allows changes to the original value.
    case refVar

    /// Whether the initializer must identify a storage location.
    var refersToPlace: Bool {
        switch self {
        case .refLet,
            .refVar:
            true
        case .let,
            .var:
            false
        }
    }
}
