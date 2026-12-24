/// The type of a value in a checked program.
public indirect enum RayoType: Hashable, Sendable, CustomStringConvertible {
    /// A number or a truth value, one of the prelude's scalar types.
    case scalar(ScalarType)
    case void
    /// A type the program declares by name, such as a struct.
    case named(TypeID)
    /// `[count of element]`: `count` values of the element's type, which lie end to end.
    case array(count: Int, element: RayoType)
    /// `*pointee`: the address of a value of the pointee's type, which the compiler doesn't track.
    case pointer(RayoType)

    public static let int = RayoType.scalar(.int)
    public static let uint = RayoType.scalar(.uint)
    public static let bool = RayoType.scalar(.bool)

    /// The prelude's type called `name`, a scalar type or Void, or nil where the prelude has none.
    public static func prelude(named name: borrowing String) -> RayoType? {
        if let scalar = ScalarType.named(copy name) {
            .scalar(scalar)
        } else if copy name == "Void" {
            .void
        } else {
            nil
        }
    }

    public var description: String {
        switch self {
        case .scalar(let scalar):
            scalar.name
        case .void:
            "Void"
        case .named(let id):
            id.name
        case .array(let count, let element):
            "[\(count) of \(element)]"
        case .pointer(let pointee):
            "*\(pointee)"
        }
    }

    /// Whether the type is an integer type, which arithmetic and orderings take.
    public var isInteger: Bool {
        if case .scalar(let scalar) = self {
            scalar.isInteger
        } else {
            false
        }
    }

    /// Whether the type's values carry a sign, as a signed integer type's do.
    public var isSigned: Bool {
        if case .scalar(let scalar) = self {
            scalar.isSigned
        } else {
            false
        }
    }

    /// Whether a value of the type converts implicitly to `target`, as an Int16 widens to an Int32.
    public func widens(to target: borrowing RayoType) -> Bool {
        if case .scalar(let source) = self, case .scalar(let targetScalar) = copy target {
            source.widens(to: targetScalar)
        } else {
            false
        }
    }

    /// Whether an `extern(c)` function takes and returns values of the type: an integer, a Bool or a pointer.
    public var passesToC: Bool {
        switch self {
        case .scalar, .pointer:
            true
        case .void, .named, .array:
            false
        }
    }

    /// Whether the type is implicitly copyable: a value of it that a position takes from a place is copied, and the
    /// place keeps its value, with no `copy` written. Scalars, pointers and enums without payloads qualify.
    public var isImplicitlyCopyable: Bool {
        switch self {
        case .scalar, .pointer:
            true
        case .named(.structure(let id)):
            id.kind == .enumeration(hasPayload: false)
        case .void, .array:
            false
        }
    }
}
