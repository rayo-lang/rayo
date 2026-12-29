/// What the runs on other targets do at a `static if`, in code that this target doesn't compile.
public struct OtherTargetRuns: Equatable, Sendable {
    /// The locals that some branch which the target doesn't take may read, or whose values another target may keep, in
    /// the order the body declares them. What each holds at the `static if` counts as read here too.
    public let readLocals: [LocalID]
    /// The steps that a run on each other platform takes in place of the branch that the target takes, or nil where it
    /// takes that branch too. Every `static if` lists the platforms in the same order.
    public let steps: [[RunStep<LocalPlace>]?]

    public init(reading readLocals: consuming [LocalID], taking steps: consuming [[RunStep<LocalPlace>]?]) {
        self.readLocals = readLocals
        self.steps = steps
    }

    /// The jumps by which some run may leave the `static if`.
    public var jumpsOut: Set<RunJump> {
        steps.reduce(into: []) { jumps, steps in
            RunStep.addJumps(outOf: steps ?? [], to: &jumps)
        }
    }
}
