public import RayoSource

/// A statement and its location in the source file.
public struct Stmt: SyntaxNode {
    public var kind: StmtKind
    public var location: SourceLocation
}

/// The form of a statement and the expressions or blocks it contains.
public indirect enum StmtKind: Sendable {
    /// A local declaration can introduce several bindings separated by commas.
    case declaration(LocalBindingKind, [Binding])
    case assign(target: Expr, op: AssignOperator, value: Expr)
    /// An explicit discard written as `_ = value`.
    case drop(Expr)
    case expression(Expr)
    case whileStmt(condition: Expr, body: Block)
    case forStmt(ForLoop)
    /// A conditional that selects statements at compile time.
    case staticIf(StaticIf<Block>)
    case breakStmt
    case continueStmt
    case returnStmt(Expr?)
    /// Preserves names declared before a syntax error so later statements can still refer to them.
    case error(boundNames: [String])
}

extension Stmt {
    /// The statement's immediate expressions and blocks in source order, including all branches.
    public var children: [SyntaxChild] {
        switch kind {
        case .declaration(_, let bindings):
            bindings.compactMap { $0.value.map(SyntaxChild.expression) }
        case .assign(let target, _, let value):
            [.expression(target), .expression(value)]
        case .drop(let value),
            .expression(let value),
            .returnStmt(let value?):
            [.expression(value)]
        case .whileStmt(let condition, let body):
            [.expression(condition), .block(body)]
        case .forStmt(let loop):
            loop.children
        case .staticIf(let staticIf):
            staticIf.children
        case .breakStmt,
            .continueStmt,
            .returnStmt(nil),
            .error:
            []
        }
    }
}
