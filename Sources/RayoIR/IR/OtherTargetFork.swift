import RayoCheckedModule

/// Where the runs on other targets part from this target's run, at a `static if`, and where each of them joins the
/// body's own code again.
public struct OtherTargetFork: Equatable, Sendable {
    /// What a run does to leave the `static if` by a jump.
    public struct Exit: Equatable, Sendable {
        /// The statements that end the scopes it leaves.
        public let ending: [Statement]
        /// Where it goes on to.
        public let terminator: Terminator
    }

    public let runs: OtherTargetRuns
    /// What each jump out of the `static if` does. A jump with no loop to leave goes nowhere, and is left out.
    public let exits: [RunJump: Exit]
    /// The code after the `static if`, where a run that comes to the end of its branch goes on.
    public let end: BlockID
}
