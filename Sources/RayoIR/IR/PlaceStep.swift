import RayoCheckedProgram

/// A step from a place to a part of the value it holds. Steps into fields order as the fields' declarations do, and
/// come before steps into elements.
public enum PlaceStep: Hashable, Comparable, Sendable {
    /// Steps into a struct's field, by its place in its struct's declaration.
    case field(Int)
    /// Steps into an array's element at an index the IR writes, which lies below the array's count.
    case element(Int)
    /// Steps into an array's element at the index a UInt local holds, which an `index` operation that stored it
    /// checked against the array's count.
    case elementAt(LocalID)

    /// The type of the part the step leads into from a value of type `holder`, in a program whose structs `types`
    /// holds.
    func type(from holder: RayoType, types: TypeTable) -> RayoType {
        switch (self, holder) {
        case (.field(let index), .named(.structure(let id))): types[id].fields[index].type
        case (.element, .array(_, let element)), (.elementAt, .array(_, let element)): element
        // Lowering steps into a field only of a struct, and into an element only of an array.
        case (.field, _), (.element, _), (.elementAt, _):
            preconditionFailure("the IR steps into a part of \(holder), which has none")
        }
    }

    /// Whether the step may lead into the same part as `other` does, from one value. Two fields are one part where
    /// they are one field, and so are two elements at indices the IR writes. An element at an index a local holds
    /// may be any element.
    func mayLeadToSamePart(as other: PlaceStep) -> Bool {
        switch (self, other) {
        case (.elementAt, .element), (.elementAt, .elementAt), (.element, .elementAt): true
        default: self == other
        }
    }
}
