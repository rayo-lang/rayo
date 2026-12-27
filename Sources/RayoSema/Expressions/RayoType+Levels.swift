import RayoCheckedModule

extension RayoType {
    /// How many arrays and pointers nest in the type, each the element or the pointee of the one around it: none for a
    /// type that is neither.
    var typeLevels: Int {
        switch self {
        case .array(_, let inner),
            .pointer(let inner):
            1 + inner.typeLevels
        case .scalar,
            .void,
            .named:
            0
        }
    }
}
