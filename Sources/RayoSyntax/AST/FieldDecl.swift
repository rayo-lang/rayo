public import RayoSource

/// A stored field in a struct header, with an optional type annotation and default value.
public struct FieldDecl: SyntaxNode, NamedDeclaration {
    public var kind: FieldKind
    public let identifier: Identifier
    public var type: TypeExpr?
    public var defaultValue: Expr?
    public let location: SourceLocation
}

/// The keyword that determines whether a stored field can change.
public enum FieldKind: Sendable, Hashable {
    case `let`
    case `var`
}
