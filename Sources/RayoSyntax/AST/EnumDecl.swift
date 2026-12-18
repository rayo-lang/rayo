public import RayoSource

/// An enum's cases in declaration order and the members in its body.
public struct EnumDecl: Sendable {
    public let name: String
    public let nameRange: SourceRange
    public let cases: [EnumCaseDecl]
    public let members: [Declaration]
}
