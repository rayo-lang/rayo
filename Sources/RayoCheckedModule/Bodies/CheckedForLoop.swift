import RayoSource

/// A `for` loop: the values it goes over, and what it runs for each.
public struct CheckedForLoop: Sendable {
    public let subject: CheckedRange
    /// What holds each value for a pass, or nil where the source names none.
    public let name: LoopName?
    /// The `where` condition, a Bool. The body runs only for the values it holds for.
    public let condition: CheckedExpr?
    public let body: [CheckedStmt]

    public init(
        subject: consuming CheckedRange,
        name: consuming LoopName?,
        condition: consuming CheckedExpr?,
        body: consuming [CheckedStmt],
    ) {
        self.subject = subject
        self.name = name
        self.condition = condition
        self.body = body
    }
}

/// The local that a loop's name declares.
public struct LoopName: Sendable {
    public let local: LocalID
    /// Where the source declares the name.
    public let range: SourceLocation

    public init(local: consuming LocalID, range: consuming SourceLocation) {
        self.local = local
        self.range = range
    }
}

/// The integers from one bound to another. It holds none where the lower bound is past the upper one.
public struct CheckedRange: Sendable {
    /// The bounds, two integers of one type, which run in this order before the first pass.
    public let lower: CheckedExpr
    public let upper: CheckedExpr
    /// Whether the range holds its upper bound.
    public let includesUpper: Bool
    /// The type of the bounds and of each integer between them.
    public let type: ScalarType
    public let range: SourceLocation

    public init(
        lower: consuming CheckedExpr,
        upper: consuming CheckedExpr,
        includesUpper: consuming Bool,
        type: consuming ScalarType,
        range: consuming SourceLocation,
    ) {
        self.lower = lower
        self.upper = upper
        self.includesUpper = includesUpper
        self.type = type
        self.range = range
    }
}
