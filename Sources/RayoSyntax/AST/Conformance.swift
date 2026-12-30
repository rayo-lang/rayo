public import RayoSource

/// A protocol that a type or an extension lists after its header's `:`, or opts out of with a `~` before it, such as
/// `Copyable` or `~Copyable`.
public struct Conformance: SyntaxNode {
    /// Whether a `~` opts the type out of the protocol.
    public let isOptOut: Bool
    /// The protocol's name, as the source writes it. Whether it names a protocol is for checking to say.
    public let type: TypeExpr
    public let location: SourceLocation
}
