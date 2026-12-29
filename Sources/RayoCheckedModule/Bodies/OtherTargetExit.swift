/// A place where a run on another target leaves early, in a branch that only that target compiles, and which values
/// from before the branch it leaves for later code there.
public struct OtherTargetExit: Sendable {
    /// What the run leaves, and the branch with it.
    public enum Scope: Sendable {
        /// The function, by a `return`.
        case function
        /// The pass of the innermost loop around the branch, by a `break` or a `continue`.
        case pass
    }

    /// A local, or the part of one that a path of fields leads to.
    public struct Part: Sendable {
        public let local: LocalID
        /// The fields that lead from the local to the part, the outermost first, each by its place in its struct's
        /// declaration. Empty for the whole local.
        public let fields: [Int]

        public init(of local: consuming LocalID, at fields: consuming [Int]) {
            self.local = local
            self.fields = fields
        }
    }

    public let scope: Scope
    /// The parts that every run which leaves here gives a new value first, in the order it does.
    public let overwritten: [Part]
    /// The locals whose values, or whose places' values where they name one, outlive the scope. Any other local ends
    /// with it.
    public let handedOn: [LocalID]

    public init(
        from scope: consuming Scope,
        overwriting overwritten: consuming [Part],
        handingOn handedOn: consuming [LocalID],
    ) {
        self.scope = scope
        self.overwritten = overwritten
        self.handedOn = handedOn
    }
}
