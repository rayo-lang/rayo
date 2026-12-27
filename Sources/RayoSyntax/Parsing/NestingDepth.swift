/// What a program can nest. Each kind has a depth of its own and a limit that no real program comes near, so every
/// stage can recurse through nested code and types.
public enum NestingKind {
    /// Expressions and blocks share a counter. It goes on into the body that gives a called function its result type.
    case expression
    /// Struct and enum bodies share a counter.
    case typeBody
    /// Each array and each pointer in a type adds one level, whether the type is written or inferred.
    case type
    /// Each struct or enum adds one level to those whose values it holds, in arrays or not. The checker counts these.
    case containment

    /// The most levels that may nest.
    public var maximumDepth: Int {
        switch self {
        case .expression:
            1_000
        case .typeBody, .type, .containment:
            64
        }
    }
}

/// Tracks the current nesting depths and the deepest expression or block in a subtree.
struct NestingDepth: ~Copyable {
    private var expressionDepth = 0
    private var deepestLevel = 0

    private var typeBodyDepth = 0
    private var typeDepth = 0

    /// Counts the levels below the root of the expression being measured.
    var levels: Int {
        deepestLevel - expressionDepth
    }

    /// Whether a block fits below the current depth.
    var hasRoomForBlock: Bool {
        expressionDepth < NestingKind.expression.maximumDepth
    }

    /// Enters one level if the construct fits within its nesting limit.
    mutating func enter(_ kind: borrowing NestingKind) -> Bool {
        switch kind {
        case .expression:
            enterExpression()
        case .typeBody:
            Self.enter(&typeBodyDepth, upTo: kind.maximumDepth)
        case .type:
            Self.enter(&typeDepth, upTo: kind.maximumDepth)
        case .containment:
            preconditionFailure("the parser doesn't know what a type holds")
        }
    }

    /// Enters one level of an expression or a block, and includes it in the measurement, if it fits.
    private mutating func enterExpression() -> Bool {
        guard record(levels: 1) else {
            return false
        }
        expressionDepth += 1
        return true
    }

    /// Enters one level of the construct that `depth` counts, unless it is already at `limit`.
    private static func enter(_ depth: inout Int, upTo limit: borrowing Int) -> Bool {
        guard depth < limit else {
            return false
        }
        depth += 1
        return true
    }

    mutating func leave(_ kind: borrowing NestingKind) {
        switch kind {
        case .expression:
            expressionDepth -= 1
        case .typeBody:
            typeBodyDepth -= 1
        case .type:
            typeDepth -= 1
        case .containment:
            preconditionFailure("the parser doesn't know what a type holds")
        }
    }

    /// Includes a completed expression in the measurement if it fits at the current depth.
    mutating func record(levels: borrowing Int) -> Bool {
        let depth = expressionDepth + levels
        guard depth <= NestingKind.expression.maximumDepth else {
            return false
        }
        deepestLevel = max(deepestLevel, depth)
        return true
    }

    /// Starts a fresh measurement and saves the enclosing expression's deepest level.
    mutating func beginMeasurement() -> Int {
        let enclosing = deepestLevel
        deepestLevel = expressionDepth
        return enclosing
    }

    /// Includes the measured subtree in its enclosing expression.
    mutating func endMeasurement(enclosing: borrowing Int) {
        deepestLevel = max(enclosing, deepestLevel)
    }
}
