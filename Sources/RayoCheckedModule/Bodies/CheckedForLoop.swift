import RayoSource

/// A `for` loop: the values it goes over, and what it runs for each.
public struct CheckedForLoop: Sendable {
    public let subject: LoopSubject
    /// What holds each value for a pass, or nil where the source names none.
    public let name: LoopName?
    /// The `where` condition, a Bool. The body runs only for the values it holds for.
    public let condition: CheckedExpr?
    public let body: [CheckedStmt]

    public init(
        subject: consuming LoopSubject,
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

/// What a `for` loop goes over.
public enum LoopSubject: Sendable {
    case range(CheckedRange)
    case array(HeldArray)
}

/// The local that a loop's name declares. It owns each integer of a range, and has each element of an array as the
/// array's `elementUse` says.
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

/// An array that a loop goes over, from its first element to its last. A hidden local holds it, or a reference to it,
/// until the loop ends.
public struct HeldArray: Sendable {
    public let local: LocalID
    /// What gives the local its value, once, before the first pass.
    public let value: CheckedExpr
    public let count: UInt64
    public let element: RayoType
    /// How each pass takes its element from the array, whether or not the loop names it.
    public let elementUse: PartUse

    public init(
        local: consuming LocalID,
        value: consuming CheckedExpr,
        count: consuming UInt64,
        element: consuming RayoType,
        elementUse: consuming PartUse,
    ) {
        self.local = local
        self.value = value
        self.count = count
        self.element = element
        self.elementUse = elementUse
    }
}
