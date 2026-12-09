public import RayoSource

/// `modifiers func name(parameters) -> Result { … }`, where the modifiers and the result type are optional, or
/// `law func name(parameters) { … }`, a law: a function whose body asserts what must hold for every value of its
/// parameters, which a verifier proves.
public struct FuncDecl: Sendable {
    /// The words before `func`, in source order.
    public var modifiers: [FuncModifier]
    public var name: String
    public var nameRange: SourceRange
    public var parameters: [Param]
    public var result: TypeExpr?
    public var body: Block
    /// Whether the function is a law, which only verification runs.
    public var isLaw = false

    /// Whether the function is written `static`, as a type's static member.
    public var isStatic: Bool {
        modifiers.contains { $0.kind == .static }
    }
}
