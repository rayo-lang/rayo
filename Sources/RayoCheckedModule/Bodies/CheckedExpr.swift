import RayoSource

public struct CheckedExpr: Sendable {
    public let kind: CheckedExprKind
    public var type: RayoType
    public var range: SourceLocation
    /// Whether evaluating the value may change a place that code around it reads. Each expression works it out from
    /// its parts, once, and `PointerEffects` settles it where the functions that the expression calls decide.
    let placeChanges: PlaceChanges
    /// Whether the value is a place that its position lends, on some path at least, so the place keeps it. Each
    /// expression works this out once too.
    public let lendsPlace: Bool
    /// Whether the value may lie in a temporary, on some path at least, since nothing else holds it. Each expression
    /// works this out once too.
    public let mayLieInTemporary: Bool

    public init(kind: consuming CheckedExprKind, type: consuming RayoType, range: consuming SourceLocation) {
        // Work out what the stages ask of the kind.
        placeChanges = kind.placeChanges
        lendsPlace = kind.lendsPlace
        mayLieInTemporary = kind.mayLieInTemporary

        // Keep the kind with what every expression has.
        self.kind = kind
        self.type = type
        self.range = range
    }
}

public indirect enum CheckedExprKind: Sendable {
    /// An integer literal's value, and the integer type, the expression's, that holds it. The literal names the type
    /// as a scalar, which its constant in the IR needs, where the expression's type could be any type.
    case integerLiteral(Int128, ScalarType)
    /// A literal's value, rounded to the floating-point type, the expression's, that holds it. A Double holds the
    /// values of every such type exactly.
    case floatLiteral(Double, ScalarType)
    case boolLiteral(Bool)
    /// The value of a place that the source writes on its own, and what its position does with the place, which
    /// checking decides: copies its value, moves it out, lends the place or borrows it.
    case place(CheckedPlace, PlaceUse)
    /// A copy of the value of a place, which the place keeps wherever the copy is used.
    case copy(CheckedPlace)
    /// The value moved out of a place, which then holds no value until it is assigned again, wherever the value is
    /// used.
    case consume(CheckedPlace)
    /// The count of the array a place holds, a UInt that the array's type fixes. It uses the array, which must hold
    /// a value, but loads none of it, and what naming the place does still runs, such as a call that gives its root.
    /// The source writes `count` at `nameRange`.
    case arrayCount(CheckedPlace, count: UInt64, nameRange: SourceLocation)
    /// Reads the active case's tag without reading its payload.
    case discriminant(CheckedPlace)
    case unary(CheckedUnaryOperator, CheckedExpr)
    /// Evaluates both operands, from left to right, and computes a value from them.
    case binary(CheckedBinaryOperator, CheckedExpr, CheckedExpr)
    /// Evaluates the left operand, a Bool, and the right one only where the left one doesn't decide the value.
    case shortCircuit(ShortCircuitOperator, CheckedExpr, CheckedExpr)
    /// A call of the callee with the arguments.
    case call(Callee, arguments: [CheckedArgument])
    /// Runs `then` when the Bool `condition` is true, and `otherwise` when it is false, and gives the value of the
    /// branch that runs.
    case `if`(condition: CheckedExpr, then: CheckedBranch, otherwise: CheckedBranch)
    /// Runs the first arm that takes the subject's value, and gives the arm's.
    case match(CheckedMatch)
    /// Runs the statements, then gives the final expression's value. A block that exits or gives Void needs none.
    case block(statements: [CheckedStmt], value: CheckedExpr?)
    /// An array of the elements' values, each of the array's element type, evaluated from first to last and taken
    /// as the array's own.
    case arrayLiteral([CheckedExpr])
    /// An array whose every element is a copy of the value, which is evaluated once, even for an array of no
    /// elements, and which the array copies rather than takes.
    case filledArray(CheckedExpr)
}

/// A branch of an `if` or a match: the statements it runs, then the value it ends in.
public struct CheckedBranch: Sendable {
    public var statements: [CheckedStmt]
    /// The value the `if` or the match gives when the branch runs. It is nil where the branch gives none:
    /// - in an `if` or a match that is a statement
    /// - in a Void branch that ends in a statement
    /// - in a branch no run reaches the end of
    public var value: CheckedExpr?

    public init(statements: consuming [CheckedStmt], value: consuming CheckedExpr?) {
        self.statements = statements
        self.value = value
    }
}
