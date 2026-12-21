public import RayoSource

/// A name and the location of its token.
public struct Identifier: SyntaxNode {
    public let text: String
    public let location: SourceLocation
}

/// How a name specifies where to look up its identifier.
public enum Qualification: Sendable {
    /// A bare name such as `state` uses the current scope.
    case unqualified
    /// A leading dot, as in `.idle`, leaves the type to the surrounding expression.
    case implicit
    /// The expression before the dot supplies the base, as in `player.state`.
    case explicit(Expr)
}
