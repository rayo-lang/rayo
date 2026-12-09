public import RayoSource

/// `modifiers func name(parameters) -> Result { … }`, where the modifiers and the result type are optional.
public struct FuncDecl: Sendable {
    /// The words before `func`, in source order.
    public var modifiers: [FuncModifier]
    public var name: String
    public var nameRange: SourceRange
    public var parameters: [Param]
    public var result: TypeExpr?
    public var body: Block

    /// Whether the function is written `static`, as a type's static member.
    public var isStatic: Bool {
        modifiers.contains { $0.kind == .static }
    }
}
