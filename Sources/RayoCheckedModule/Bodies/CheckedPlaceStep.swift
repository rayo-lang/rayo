import RayoSource

/// A step from a place to a part of the value it holds.
public enum CheckedPlaceStep: Sendable {
    /// Steps into a struct's field, given by its index and its declaration. The source writes the field's name at
    /// `nameRange`, and names the place the step leads to at `range`, from the root through that name.
    case field(Int, Field, nameRange: SourceLocation, range: SourceLocation)
    /// Selects a payload by its position within the matched case.
    case payload(EnumCaseID, Int, range: SourceLocation)
    /// Steps into an array's element, at the index a UInt value gives, which must lie below the array's count. A UInt
    /// literal index always does, since checking reports one that doesn't. The source names the place the step leads
    /// to at `range`, from the root through the `]`.
    case element(index: CheckedExpr, count: UInt64, range: SourceLocation)
}
