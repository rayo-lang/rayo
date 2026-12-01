import RayoCheckedProgram

/// A step of a place that leads into a part that the value it steps from doesn't have, which no lowering of a checked
/// program writes: a step into a part, or one from a local to the place at the address it holds.
public struct UnfitStep: Error {
    /// The step, or nil where it leads from a local to the place at its address.
    public var step: PlaceStep?
    /// The type of the value the step steps from.
    public var holder: RayoType

    public init(_ step: PlaceStep, from holder: RayoType) {
        self.step = step
        self.holder = holder
    }

    /// The step from a local of type `holder` to the place at the address it holds.
    public init(pointeeFrom holder: RayoType) {
        step = nil
        self.holder = holder
    }

    /// What the step leads into, as a violation names it, such as `field 0` or `the pointee`.
    public var part: String {
        step?.description ?? "the pointee"
    }
}
