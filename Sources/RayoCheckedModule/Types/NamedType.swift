public import RayoDiagnostics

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

    /// Whether the type declares a `deinit`, which runs as a value of it is destroyed.
    public var declaresDeinit: Bool {
        switch self {
        case .structure(let type):
            type.declaresDeinit
        case .enumeration(let type):
            type.declaresDeinit
        }
    }

    /// What in the type's own declaration makes it move-only, or nil where only what it holds may.
    public var moveOnlyReason: MoveOnlyCause.Reason? {
        if optsOutOfCopying {
            .optsOut
        } else if declaresDeinit {
            .declaresDeinit
        } else {
            nil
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
