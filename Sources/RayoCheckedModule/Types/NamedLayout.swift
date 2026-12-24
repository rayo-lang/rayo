/// How a value of a named type lies in memory.
enum NamedLayout: Sendable {
    case structure(StructLayout)
    case enumeration(EnumLayout)

    /// The size and alignment of the whole value.
    var layout: Layout {
        switch self {
        case .structure(let structure):
            structure.layout
        case .enumeration(let enumeration):
            enumeration.layout
        }
    }
}
