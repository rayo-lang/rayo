/// A local, or a part of one.
public struct LocalPlace: Equatable, Sendable {
    /// A step from a value to a part of it.
    public enum Step: Equatable, Sendable {
        /// Steps into a struct's field, by its place in its struct's declaration.
        case field(Int)
        /// Steps into an array's element, at an index that the source writes and that lies below the array's count, or
        /// nil for one that may be any element.
        case element(UInt64?)
    }

    public let local: LocalID
    /// The steps that lead from the local to the part, the outermost first. Empty for the whole local.
    public let steps: [Step]

    public init(of local: consuming LocalID, at steps: consuming [Step]) {
        self.local = local
        self.steps = steps
    }
}
