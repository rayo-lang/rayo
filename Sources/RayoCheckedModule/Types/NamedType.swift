/// A type the program declares by name.
public enum NamedType: Equatable, Sendable {
    case structure(StructType)
    case enumeration(EnumType)

    public var name: String {
        switch self {
        case .structure(let type):
            type.name
        case .enumeration(let type):
            type.name
        }
    }

    /// Whether the type lists `~Copyable`, so its values are never copied, whatever they hold.
    public var optsOutOfCopying: Bool {
        switch self {
        case .structure(let type):
            type.optsOutOfCopying
        case .enumeration(let type):
            type.optsOutOfCopying
        }
    }

    /// The type of each value that a value of the type may hold: a struct's fields, or the payloads of all of an
    /// enum's cases.
    var heldTypes: [RayoType] {
        switch self {
        case .structure(let type):
            type.fields.map(\.type)
        case .enumeration(let type):
            type.cases.flatMap { $0.payload.map(\.type) }
        }
    }
}
