import RayoSource

/// The path that a run on another target takes from a point of a body, in code that only that target compiles, to where
/// it joins the body's own code again or returns. The code's reads are left out, since nothing checks what it means.
public struct OtherTargetPath: Equatable, Sendable {
    /// The places that the path gives a new value first, in order.
    public let overwritten: [Place]
    /// The statements that then end the scopes it leaves.
    public let ending: [Statement]
    /// Where it goes on to.
    public let terminator: Terminator
    /// Where the source writes the jump that the path makes.
    public let range: SourceLocation
}
