import RayoCheckedModule
import RayoSource

public enum IRLocal: Equatable, Sendable {
    /// A local or a parameter that the source declares, with the name and the kind it declares it with, and where it
    /// declares the name. Its kind is never one that names a place, which `reference` stands for.
    case source(name: String, kind: LocalKind, type: RayoType, range: SourceLocation)
    /// A name that the source declares for a place, such as a `ref let` or a payload of a borrowed match, or, where the
    /// name is nil, a hidden local that refers to the subject of a match or a loop. It holds the address of the place,
    /// whose value is of type `to`, and borrows it to read or to change, as `lent` says.
    case reference(name: String?, to: RayoType, lent: AddressLend, range: SourceLocation)
    /// A temporary that lowering adds to hold a value it computes, or a hidden local that owns a statement's subject.
    case temporary(RayoType)
    /// A reference that lowering adds for the place that a branch gives. It holds the address of the place, whose value
    /// is of type `to`, for the operation that later reaches the place, and borrows nothing itself. Where it `isTaken`,
    /// each branch gives up its value, which a call moves out through the reference. Otherwise the branch lends it.
    case temporaryReference(to: RayoType, isTaken: Bool)

    /// The type of the value the local holds, which for a reference is the address of the place it names.
    public var type: RayoType {
        switch self {
        case .source(_, _, let type, _),
            .temporary(let type):
            type
        case .reference(_, let referent, _, _),
            .temporaryReference(let referent, _):
            .pointer(referent)
        }
    }

    /// The name the source declares the local with, or nil for one it doesn't name.
    public var name: String? {
        switch self {
        case .source(let name, _, _, _):
            name
        case .reference(let name, _, _, _):
            name
        case .temporary,
            .temporaryReference:
            nil
        }
    }

    /// The kind the source declares the local with, or that a hidden reference has, or nil for a temporary.
    public var kind: LocalKind? {
        switch self {
        case .source(_, let kind, _, _):
            kind
        case .reference(_, _, .shared, _):
            .refLet
        case .reference(_, _, .mutable, _):
            .refVar
        case .temporary,
            .temporaryReference:
            nil
        }
    }

    /// Whether the local names a place, whose address it holds.
    public var isReference: Bool {
        switch self {
        case .reference,
            .temporaryReference:
            true
        case .source,
            .temporary:
            false
        }
    }

    /// The convention of the parameter the local is, or nil where it is no parameter.
    public var parameterConvention: ParameterConvention? {
        // A reference to a place is no parameter.
        guard case .source(_, let kind, _, _) = self else {
            return nil
        }
        return kind.parameterConvention
    }
}
