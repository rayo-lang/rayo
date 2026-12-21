import RayoCheckedModule

/// A step from a place to a part of the value it holds. Steps into fields order as the fields' declarations do, and
/// come before steps into elements.
public enum PlaceStep: Hashable, Comparable, Sendable {
    /// Steps into a struct's field, by its place in its struct's declaration.
    case field(Int)
    /// The active case, independent of its payload.
    case discriminant
    /// A position within one case, after the match has selected it.
    case payload(EnumCaseID, Int)
    /// Steps into an array's element at an index the IR writes, which lies below the array's count.
    case element(Int)
    /// Steps into an array's element at the index a UInt local holds, which an `index` operation that stored it
    /// checked against the array's count.
    case elementAt(LocalID)

    /// The type of the part the step leads into from a value of type `holder`, in a program whose structs `types`
    /// holds.
    func type(from holder: consuming RayoType, types: borrowing TypeTable) -> RayoType {
        switch (self, holder) {
        case (.field(let index), .named(.structure(let id))):
            return types[id].fields[index].type
        case (.discriminant, .named(.structure(let id))):
            guard let cases = types[id].cases else {
                preconditionFailure("only an enum has a discriminant")
            }
            return .scalar(EnumCase.tagType(forCount: cases.count))
        case (.payload(let variant, let position), .named(.structure(let id))):
            let type = types[id]
            return type.fields[type.payloadField(of: variant, at: position)].type
        case (.element, .array(_, let element)),
            (.elementAt, .array(_, let element)):
            return element
        // Lowering steps into a field only of a struct, and into an element only of an array.
        case (.field, _),
            (.discriminant, _),
            (.payload, _),
            (.element, _),
            (.elementAt, _):
            preconditionFailure("the IR steps into a part of \(holder), which has none")
        }
    }

    /// Compares steps within the same layout. An index held in a local may select any element.
    func mayLeadToSamePart(as other: consuming PlaceStep) -> Bool {
        switch (self, other) {
        case (.elementAt, .element),
            (.elementAt, .elementAt),
            (.element, .elementAt):
            true
        default:
            self == other
        }
    }
}
