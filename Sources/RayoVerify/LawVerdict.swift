public import RayoCheckedProgram
public import RayoSource

/// What verifying a law found.
public struct LawVerdict: Sendable {
    public var law: FunctionID
    public var outcome: Outcome

    public enum Outcome: Sendable {
        /// No input makes a run of the law fail, within the loops and calls the verifier follows, and no run goes past
        /// them.
        case proved
        /// Some input makes a run panic: the findings hold each check that a run can fail, a panic or a bound alike.
        case failed([Finding])
        /// No input makes a run panic within the loops and calls the verifier follows, but a run may go past them, or
        /// the solver couldn't decide a check: the findings hold each such check.
        case unproved([Finding])
        /// The law reaches code the verifier can't follow.
        case unsupported(UnsupportedCode)
    }

    /// A check that a run of the law may fail.
    public struct Finding: Sendable {
        public var reason: CheckReason
        public var range: SourceRange
        /// Values of the law's inputs that make a run fail the check, each with its input's name, or nil where the
        /// solver couldn't decide whether any do.
        public var counterexample: [(name: String, value: String)]?
    }
}
