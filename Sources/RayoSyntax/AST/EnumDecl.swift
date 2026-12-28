public import RayoSource

/// An enum declaration stores its cases in declaration order, separately from methods and nested types.
public struct EnumDecl: NamedDeclaration {
    public let identifier: Identifier
    /// The protocols the enum lists, or opts out of, after its `:`, in source order.
    public let conformances: [Conformance]
    public let cases: [EnumCaseDecl]
    /// The name of each case that failed to parse, or nil where the parser couldn't read it.
    public let failedCases: [Identifier?]
    public let members: [Declaration]
}

/// An enum case with an optional payload. Each payload value has a type and an optional label.
public struct EnumCaseDecl: SyntaxNode, NamedDeclaration {
    public let identifier: Identifier
    public let payload: [LabeledType]
    public let location: SourceLocation
}

/// A type with an optional label, such as `Int` or `count: Int`.
public struct LabeledType: SyntaxNode {
    public let label: Identifier?
    public let type: TypeExpr

    public var location: SourceLocation {
        guard let label else {
            return type.location
        }

        return label.location.to(type.location)
    }
}
