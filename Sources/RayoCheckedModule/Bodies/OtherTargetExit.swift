import RayoSource

/// A jump that a run on another target makes out of a branch that only that target compiles.
public struct OtherTargetExit: Sendable {
    /// The statement that makes the jump, which goes where one of its kind here would.
    public enum Jump: Sendable {
        case `return`
        case `break`
        case `continue`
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

    public let jump: Jump
    /// The parts that every run which makes the jump gives a new value first, in the order it does.
    public let overwritten: [Part]
    /// Where the source writes the jump.
    public let range: SourceLocation

    public init(_ jump: consuming Jump, overwriting overwritten: consuming [Part], at range: consuming SourceLocation) {
        self.jump = jump
        self.overwritten = overwritten
        self.range = range
    }
}
