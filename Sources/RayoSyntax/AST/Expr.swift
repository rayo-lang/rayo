public import RayoSource

/// A parsed expression and the span of source text it covers.
public struct Expr: SyntaxNode {
    public var kind: ExprKind
    public var location: SourceLocation
    /// The parser checks this depth against its nesting limit.
    let levels: Int

    /// The expression inside all surrounding pairs of parentheses.
    public var unparenthesized: Expr {
        var expression = self
        while case .parenthesized(let inner) = expression.kind {
            expression = inner
        }
        return expression
    }

    /// The identifier when the expression is a bare name such as `player`.
    public var unqualifiedName: Identifier? {
        guard case .name(.unqualified, let identifier) = kind else {
            return nil
        }

        return identifier
    }

    /// Computes the nesting depth from the expression's parts.
    init(kind: consuming ExprKind, location: consuming SourceLocation) {
        self.levels = kind.levels
        self.kind = kind
        self.location = location
    }
}

private extension ExprKind {
    /// An expression with no children has depth zero. Each enclosing expression adds one level.
    var levels: Int {
        switch self {
        case .intLiteral,
            .floatLiteral,
            .boolLiteral,
            .name(.unqualified, _),
            .name(.implicit, _):
            0
        case .name(.explicit(let base), _),
            .copy(let base),
            .consume(let base),
            .reference(let base),
            .mutableReference(let base),
            .unary(_, let base),
            .unsafe(let base),
            .parenthesized(let base):
            base.levels + 1
        case .binary(_, let left, let right),
            .range(_, let left, let right),
            .element(let left, index: let right):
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

/// The syntax of an expression, including any operands or nested expressions.
public indirect enum ExprKind: Sendable {
    /// The magnitude of the digits before the checker applies any unary minus.
    case intLiteral(IntegerMagnitude)
    /// The digits before the checker applies any unary minus, as the token holds them.
    case floatLiteral(String)
    /// A literal `true` or `false`.
    case boolLiteral(Bool)
    /// The elements of an array literal in source order.
    case arrayLiteral([Expr])

    /// A reference to a name. The identifier covers only the final token.
    case name(Qualification, Identifier)
    /// The callee and its arguments in source order.
    case call(callee: Expr, arguments: [Argument])
    /// An indexed access such as `items[i]`.
    case element(Expr, index: Expr)

    /// One pair of parentheses around an expression.
    case parenthesized(Expr)
    /// A prefix operator and its operand.
    case unary(UnaryOperator, Expr)
    /// The operator followed by the left and right operands.
    case binary(BinaryOperator, Expr, Expr)
    /// A range from its lower bound to its upper one, such as `0..<n`.
    case range(RangeOperator, Expr, Expr)

    /// `copy` leaves the original value available.
    case copy(Expr)
    /// `consume` moves the value out. Its source must receive a new value before it can be read again.
    case consume(Expr)
    /// `&` borrows a value for reading.
    case reference(Expr)
    /// A request for exclusive write access to the operand.
    case mutableReference(Expr)

    /// An `if` gets its value from the branch that runs.
    case `if`(IfExpr)
    /// A `when` takes its value from the first matching arm. A false `where` guard skips that arm.
    case when(WhenExpr)

    /// An expression marked `unsafe` to allow an unsafe operation.
    case unsafe(Expr)
    /// An `unsafe` block can stand alone or supply the value of its final expression.
    case unsafeBlock(UnsafeBlock)
}

/// A call argument with an optional label.
public struct Argument: SyntaxNode {
    public var label: String?
    public var value: Expr
    /// The argument's location includes its label when present.
    public var location: SourceLocation
}

extension Expr {
    /// Direct child expressions and blocks in source order. This includes every branch of an `if` or `when`.
    public var children: [SyntaxChild] {
        switch kind {
        case .intLiteral,
            .floatLiteral,
            .boolLiteral,
            .name(.unqualified, _),
            .name(.implicit, _):
            []
        case .name(.explicit(let base), _),
            .copy(let base),
            .consume(let base),
            .reference(let base),
            .mutableReference(let base),
            .unary(_, let base),
            .unsafe(let base),
            .parenthesized(let base):
            [.expression(base)]
        case .binary(_, let left, let right),
            .range(_, let left, let right):
            [.expression(left), .expression(right)]
        case .element(let base, let index):
            [.expression(base), .expression(index)]
        case .call(let callee, let arguments):
            Self.callChildren(callee: callee, arguments: arguments.span)
        case .arrayLiteral(let elements):
            elements.map(SyntaxChild.expression)
        case .if(let ifExpr):
            ifExpr.children
        case .when(let match):
            match.children
        case .unsafeBlock(let unsafeBlock):
            [.block(unsafeBlock.block)]
        }
    }

    /// Visits the callee first, followed by each argument value in source order.
    private static func callChildren(
        callee: consuming Expr,
        arguments: borrowing Span<Argument>,
    ) -> [SyntaxChild] {
        var children: [SyntaxChild] = []
        children.reserveCapacity(1 + arguments.count)
        children.append(.expression(consume callee))

        for index in arguments.indices {
            children.append(.expression(arguments[index].value))
        }
        return consume children
    }
}
