public import RayoSource

/// An initializer in the body of a type or an extension, which makes a value of the type from other arguments than the
/// type's own parts.
public struct InitDecl: Sendable {
    /// The `init` keyword, which names the declaration in errors.
    public let keyword: SourceLocation
    public let parameters: [Param]
    public let body: Block
}
