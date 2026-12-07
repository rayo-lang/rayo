public import RayoSource

/// `extern(language) func name(parameters) -> Result`, a function that code in another language defines, with no
/// body. The result type is optional.
public struct ExternFuncDecl: Sendable {
    /// The name in the parentheses after `extern`, such as `c`.
    public var language: String
    public var languageRange: SourceRange
    public var name: String
    public var nameRange: SourceRange
    public var parameters: [Param]
    public var result: TypeExpr?
}
