import RayoCheckedModule

/// A step from a place to a part of the value it holds. Steps into fields order as the fields' declarations do, and
/// come before steps into elements.
public enum PlaceStep: Hashable, Comparable, Sendable {
    /// Steps into a struct's field, by its place in its struct's declaration.
    case field(Int)
    /// Steps into an enum's tag, the integer that tells the active case, independent of its payload.
    case discriminant
    /// A position within one case, after the match has selected it.
    case payload(EnumCaseID, Int)
    /// Steps into an array's element at an index the IR writes, which lies below the array's count.
    case element(UInt64)
    /// Steps into an array's element at the index a UInt local holds, which lies below the array's count: an `index`
    /// operation that stored it checked it, or a loop counts up to the count with it.
    case elementAt(LocalID)

    /// The type of the part the step leads into from a value of type `holder`, in a program whose structs and enums
    /// `types` holds.
    func type(from holder: consuming RayoType, types: borrowing TypeTable) -> RayoType {
        switch (self, holder) {
        // A struct or an enum gives the type by what it declares.
        case (_, .named(.structure(let id))):
            type(from: types[id])
        case (.element, .array(_, let element)),
            (.elementAt, .array(_, let element)):
            element
        // Lowering steps into an element only of an array, and into any other part only of a struct or an enum.
        case (.field, _),
            (.discriminant, _),
            (.payload, _),
            (.element, _),
            (.elementAt, _):
            preconditionFailure("the IR steps into a part of \(holder), which has none")
        }
    }

    /// The type of the part the step leads into from a value of `holder`.
    private func type(from holder: borrowing NamedType) -> RayoType {
        switch (self, copy holder) {
        case (.field(let index), .structure(let structure)):
            structure.fields[index].type
        case (.discriminant, .enumeration(let enumeration)):
            .scalar(enumeration.tag)
        case (.payload(let variant, let position), .enumeration(let enumeration)):
            enumeration.cases[variant.index].payload[position].type
        // Lowering steps into a field only of a struct, and into a tag or a payload only of an enum.
        case (_, .structure),
            (_, .enumeration):
            preconditionFailure("the IR steps into a part of '\(holder.name)' that it doesn't have")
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
