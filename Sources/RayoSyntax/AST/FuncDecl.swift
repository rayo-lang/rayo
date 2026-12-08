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
}
