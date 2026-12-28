import RayoSource

/// A match of an enum's value: the first arm that takes the value runs, and gives the match its own. The arms take
/// every value between them, so the last one takes each that the others leave.
public struct CheckedMatch: Sendable {
    /// The local that holds the subject while the arms are tried, or a reference to where it lies. No source names it.
    public let subject: LocalID
    /// What gives the local its value.
    public let value: CheckedExpr
    /// The arms in source order, at least one. Only the last may be an `else`, and the last has no guard, which could
    /// decide nothing.
    public let arms: [CheckedArm]

    public init(subject: consuming LocalID, value: consuming CheckedExpr, arms: consuming [CheckedArm]) {
        self.subject = subject
        self.value = value
        self.arms = arms
    }
}

/// An arm of a match: what selects it, and what it runs then.
public struct CheckedArm: Sendable {
    public let test: CheckedArmTest
    public let body: CheckedBranch

    public init(test: consuming CheckedArmTest, body: consuming CheckedBranch) {
        self.test = test
        self.body = body
    }
}

/// What selects an arm: one of its patterns takes the value, and its guard holds.
public struct CheckedArmTest: Sendable {
    /// The arm's patterns, in source order. An `else` has none, and takes any value.
    public let alternatives: [CheckedAlternative]
    /// The guard, a Bool, where the arm has one. The first of the patterns that takes the value names its parts.
    public let condition: CheckedExpr?
    /// Whether a subject that the match owns stays whole until the arm's body ends, since the `deinit` of a type on the
    /// way to a part that a name takes needs the whole value. The body's names then borrow their parts of it.
    public let keepsSubject: Bool

    public init(
        alternatives: consuming [CheckedAlternative],
        condition: consuming CheckedExpr?,
        keepsSubject: consuming Bool = false,
    ) {
        self.alternatives = alternatives
        self.condition = condition
        self.keepsSubject = keepsSubject
    }
}

/// One of an arm's patterns, and the names it gives to the parts of the value. An arm's patterns name the same locals.
public struct CheckedAlternative: Sendable {
    /// The pattern, which names a case of the subject's enum.
    public let pattern: CheckedPattern
    /// Declares the names that the guard reads, which borrow their parts.
    public let guardNames: [CheckedStmt]
    /// Moves the value of a consumed subject into a hidden local, where the body's names take parts out of it. Nil
    /// where they take their parts from the subject itself, or take none.
    public let owner: CheckedStmt?
    /// Declares the names that the body uses, which take their parts as the match takes its subject.
    public let bodyNames: [CheckedStmt]

    public init(
        pattern: consuming CheckedPattern,
        guardNames: consuming [CheckedStmt],
        owner: consuming CheckedStmt?,
        bodyNames: consuming [CheckedStmt],
    ) {
        self.pattern = pattern
        self.guardNames = guardNames
        self.owner = owner
        self.bodyNames = bodyNames
    }

    /// What runs once the pattern selects its arm, before the arm's body: the subject moves out where the arm takes it,
    /// and then the names take their parts.
    public var entry: [CheckedStmt] {
        (owner.map { [$0] } ?? []) + bodyNames
    }
}

/// The values that a pattern takes of the place it is tried on.
public indirect enum CheckedPattern: Sendable {
    /// Every value, as a name or `_` does.
    case any
    /// The integer, of the scalar type, that the source writes at `range`.
    case integer(Int128, ScalarType, range: SourceLocation)
    /// The Bool that the source writes at `range`.
    case bool(Bool, range: SourceLocation)
    /// The values of the case, whose payload's values `payload` takes, one pattern for each. The enum's tag is a
    /// `tag`, and the source writes the pattern at `range`.
    case enumCase(EnumCaseID, tag: ScalarType, payload: [CheckedPattern], range: SourceLocation)
}
