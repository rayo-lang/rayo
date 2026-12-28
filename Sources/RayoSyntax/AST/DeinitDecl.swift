public import RayoSource

/// What a type does with a value as it is destroyed, before its parts are.
public struct DeinitDecl: Sendable {
    /// The `deinit` keyword, which names the declaration in errors.
    public let keyword: SourceLocation
    public let body: Block
}
