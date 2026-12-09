/// What a check of a law asks a solver to rule out: a panic that a run of the law could reach, or a path longer than
/// the verifier followed, past which it can't say what happens.
public enum CheckReason: Hashable, Sendable {
    /// Integer overflow, which a debug build panics on: a verifier takes every operation as checked, as it runs there.
    case overflow
    case divisionByZero
    case remainderByZero
    case indexOutOfRange
    /// An `assert` whose condition is false.
    case assertionFailed
    /// A loop that runs more times than the verifier unrolls it.
    case loopBound(Int)
    /// A call that nests deeper than the verifier follows calls.
    case callDepth(Int)

    /// Whether a run that meets the check panics, where otherwise it only went past what the verifier follows.
    public var isPanic: Bool {
        switch self {
        case .overflow, .divisionByZero, .remainderByZero, .indexOutOfRange, .assertionFailed: true
        case .loopBound, .callDepth: false
        }
    }

    /// What a report says of a run that meets the check, as a panic message says it where the run panics.
    public var message: String {
        switch self {
        case .overflow: "integer overflow"
        case .divisionByZero: "division by zero"
        case .remainderByZero: "remainder by zero"
        case .indexOutOfRange: "index out of range"
        case .assertionFailed: "assertion failed"
        case .loopBound(let bound): "a loop may run more than \(bound) times; raise --unwind to follow it further"
        case .callDepth(let depth): "calls may nest more than \(depth) deep; raise --unwind to follow them further"
        }
    }
}
