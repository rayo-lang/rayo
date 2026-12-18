public import RayoSource

/// A parsed expression and the span of source text it covers.
public struct Expr: Sendable {
    public var kind: ExprKind
    public var range: SourceRange
    /// Nesting depth includes parentheses even though the tree has no separate nodes for them.
    let levels: Int

    /// Computes the nesting depth from the expression's parts.
    init(kind: consuming ExprKind, range: consuming SourceRange) {
        let levels = kind.levels
        self.init(kind: kind, range: range, levels: levels)
    }

    init(kind: consuming ExprKind, range: consuming SourceRange, levels: consuming Int) {
        self.kind = kind
        self.range = range
        self.levels = levels
    }
}

private extension ExprKind {
    /// An expression with no children has depth zero. Each enclosing expression adds one level.
    var levels: Int {
        switch self {
        case .intLiteral, .negativeIntLiteral, .boolLiteral, .name, .implicitMember:
            0
        case .member(let base, _, _), .copy(let base), .consume(let base), .reference(let base),
             .mutableReference(let base), .unary(_, let base), .unsafe(let base):
            base.levels + 1
        case .binary(_, let left, let right), .element(let left, index: let right):
            max(left.levels, right.levels) + 1
        case .call(let callee, let arguments):
            arguments.reduce(callee.levels) { deepest, argument in max(deepest, argument.value.levels) } + 1
        case .arrayLiteral(let elements):
            elements.isEmpty ? 0 : elements.reduce(0) { deepest, element in max(deepest, element.levels) } + 1
        case .if(let ifExpr):
            ifExpr.levels
        case .when(let match):
            match.levels
        case .unsafeBlock(let unsafeBlock):
            unsafeBlock.levels
        }
    }
}

/// The form of an expression and the parts the parser keeps for it.
public indirect enum ExprKind: Sendable {
    /// The unsigned value of an integer literal.
    case intLiteral(UInt64)
    /// Stores the magnitude as an unsigned number because the magnitude of `Int.min` exceeds `Int.max`.
    case negativeIntLiteral(UInt64)
    /// A literal `true` or `false`.
    case boolLiteral(Bool)
    /// An unqualified name, such as `state`.
    case name(String)
    /// A call keeps the expression being called and its arguments in source order.
    case call(callee: Expr, arguments: [Argument])
    /// A member with an explicit base, such as `State.idle` or `player.state`.
    case member(Expr, name: String, nameRange: SourceRange)
    /// A member such as `.idle` whose type comes from context.
    case implicitMember(name: String)
    /// A prefix operator and its operand.
    case unary(UnaryOperator, Expr)
    /// A binary operator with its left operand first and its right operand second.
    case binary(BinaryOperator, Expr, Expr)
    /// An indexed access such as `items[i]`.
    case element(Expr, index: Expr)
    /// `copy` leaves the original value available.
    case copy(Expr)
    /// `consume` moves the value out. Its source must receive a new value before it can be read again.
    case consume(Expr)
    /// `&` borrows a value for reading.
    case reference(Expr)
    /// `mutable` requests exclusive access. The checker verifies that the operand can be changed.
    case mutableReference(Expr)
    /// An `if` gets its value from the branch that runs.
    case `if`(IfExpr)
    /// A `when` takes its value from the first matching arm. A false `where` guard skips that arm.
    case when(WhenExpr)
    /// `unsafe operand`: the operand, whose code the compiler takes on trust.
    case unsafe(Expr)
    /// An `unsafe` block gets its value from its final expression.
    case unsafeBlock(UnsafeBlock)
    /// An array literal keeps its elements in source order.
    case arrayLiteral([Expr])
}

/// `label: value`, or the value alone.
public struct Argument: Sendable {
    public var label: String?
    public var value: Expr
    /// The label, when there is one, and the value.
    public var range: SourceRange
}
