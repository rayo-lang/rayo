public import RayoSource

/// Code that the verifier can't follow, such as code that reaches memory through a pointer, or calls a C function,
/// which a law reaches, so the verifier says nothing of the law.
public struct UnsupportedCode: Error, Sendable {
    /// What the code does, such as `calls the C function 'write'`.
    public var description: String
    /// Where the source does it.
    public var range: SourceRange

    init(_ description: String, at range: SourceRange) {
        self.description = description
        self.range = range
    }
}
