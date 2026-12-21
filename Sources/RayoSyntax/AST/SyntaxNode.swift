public import RayoSource

/// A piece of syntax with a known position in a source file.
public protocol SyntaxNode: Sendable {
    /// The file and coordinates of the entire node, including its first and last tokens.
    var location: SourceLocation { get }
}

/// An expression or block visited in one step of a syntax tree traversal.
public enum SyntaxChild: Sendable {
    case expression(Expr)
    case block(Block)
}
