public import RayoSource

public struct Stmt: Sendable {
    public var kind: StmtKind
    public var range: SourceRange
}

public indirect enum StmtKind: Sendable {
    /// `let`, `var`, `ref let` or `ref var`, and its bindings, separated by commas.
    case declaration(DeclarationKind, [Binding])
    case assign(target: Expr, op: AssignOperator, value: Expr)
    /// `_ = value`, which drops a value on purpose.
    case drop(Expr)
    case expression(Expr)
    /// An `if` that starts a statement, whose branches' values go unused.
    case ifStmt(IfExpr)
    case whileStmt(condition: Expr, body: Block)
    /// An `unsafe` block that starts a statement, whose last value goes unused.
    case unsafeBlock(UnsafeBlock)
    /// A `static if`, whose taken branch's statements run where it stands.
    case staticIf(StaticIf<Block>)
    case breakStmt
    case continueStmt
    case returnStmt(Expr?)
    /// A statement that failed to parse, whose syntax error was reported, with the names its `let` or `var` binds
    /// before the error, which the code after it may still use.
    case error(boundNames: [String])
}

/// `name: Type = value`, where the type and the value are optional.
public struct Binding: Sendable {
    public var name: String
    public var nameRange: SourceRange
    public var type: TypeExpr?
    /// The local's first value, or nil when the local holds none until it is assigned.
    public var value: Expr?
}

public enum AssignOperator: String, Sendable, Hashable {
    case assign = "="
    case add = "+="
    case subtract = "-="
    case multiply = "*="
    case divide = "/="
    case remainder = "%="

    /// The binary operator a compound assignment applies.
    public var binary: BinaryOperator? {
        switch self {
        case .assign: return nil
        case .add: return .add
        case .subtract: return .subtract
        case .multiply: return .multiply
        case .divide: return .divide
        case .remainder: return .remainder
        }
    }
}
