public import RayoSource

/// One case and the parts of its payload, each with an optional argument label.
public struct EnumCaseDecl: Sendable {
    public let name: String
    public let nameRange: SourceRange
    public let payload: [(label: String?, type: TypeExpr)]
}
