/// The parser tracks a separate depth for each kind of nesting.
public enum NestingKind {
    /// Expressions and blocks share a counter.
    case expression
    /// Struct and enum bodies share a counter.
    case typeBody
    /// Each array nested inside another array adds one level, including arrays inferred from literals.
    case arrayType
    /// Each `*` of a written type adds one level, wherever in the type it is.
    case pointerType

    /// Bounds recursion in the parser and type checker and the work of computing nested array layouts.
    public var maximumDepth: Int {
        switch self {
        case .expression:
            10_000
        case .typeBody, .arrayType, .pointerType:
            64
        }
    }
}

/// Tracks the current nesting depths and the deepest expression or block in a subtree.
struct NestingDepth: ~Copyable {
    private var expressionDepth = 0
    private var deepestLevel = 0

    private var typeBodyDepth = 0
    private var arrayTypeDepth = 0
    private var pointerTypeDepth = 0

    /// Counts the levels below the root of the expression being measured.
    var levels: Int {
        deepestLevel - expressionDepth
    }

    /// Enters one level if the construct fits within its nesting limit.
    mutating func enter(_ kind: borrowing NestingKind) -> Bool {
        switch kind {
        case .expression:
            guard record(levels: 1) else {
                return false
            }
            expressionDepth += 1
        case .typeBody:
            guard typeBodyDepth < kind.maximumDepth else {
                return false
            }
            typeBodyDepth += 1
        case .arrayType:
            guard arrayTypeDepth < kind.maximumDepth else {
                return false
            }
            arrayTypeDepth += 1
        case .pointerType:
            guard pointerTypeDepth < kind.maximumDepth else {
                return false
            }
            pointerTypeDepth += 1
        }
        return true
    }

    mutating func leave(_ kind: borrowing NestingKind) {
        switch kind {
        case .expression:
            expressionDepth -= 1
        case .typeBody:
            typeBodyDepth -= 1
        case .arrayType:
            arrayTypeDepth -= 1
        case .pointerType:
            pointerTypeDepth -= 1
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
