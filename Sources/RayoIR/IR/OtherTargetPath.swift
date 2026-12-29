/// What a run on another target does to the values it finds here, where it goes on to leave the function or a loop's
/// pass in code that only that target compiles.
public struct OtherTargetPath: Equatable, Sendable {
    /// The places it gives a new value first, in order, each of which destroys what the place held.
    public let overwritten: [Place]
    /// The places whose values it leaves to code that may read them.
    public let handedOn: [Place]
    /// The places whose values it destroys as it leaves.
    public let destroyed: [Place]
}
