/// How far a verification goes before it stops and says it couldn't decide: how deep it follows loops and calls, and
/// how long the solver may take over each check.
public struct VerificationLimits: Sendable, Equatable {
    /// How many times a loop runs, and how deep calls nest, before the verifier stops following them.
    public var unwind: Int
    /// How long the solver may take over one check before it gives up on it.
    public var timePerCheck: TimeLimit

    public init(unwind: Int = 16, timePerCheck: TimeLimit = .seconds(10)) {
        self.unwind = unwind
        self.timePerCheck = timePerCheck
    }
}
