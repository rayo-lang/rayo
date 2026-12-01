/// A function of the prelude whose code the compiler gives, in place of a body written in Rayo. `ptr(to:)` takes a
/// place of any type, and every other built-in takes scalar types, so a new scalar type gets its built-ins from
/// `scalarBuiltins` with no new case.
public enum Builtin: Hashable, Sendable {
    /// `print(_: &T)`, which writes the value and a newline to standard output: an integer in decimal, and a Bool as
    /// `true` or `false`.
    case print(ScalarType)
    /// `T(_: U)`, which gives a value of the type `from`, `U`, as a value of the type `to`, `T`. A value that `to`
    /// can't hold panics where overflow checks are on, and keeps the low bits that fit where they are off.
    case conversion(from: ScalarType, to: ScalarType)
    /// `ptr(to:)`, which gives the address of the place of type `of` that its argument lends as `lent` says: shared,
    /// or for change.
    case address(of: RayoType, lent: AddressLend)

    /// The name a call writes to reach `ptr(to:)`.
    package static let addressName = "ptr"

    /// The built-ins that take scalar types: a `print` of each printable scalar type, then each type's conversions,
    /// from each type in turn.
    public static var scalarBuiltins: [Builtin] {
        ScalarType.printable.map(Builtin.print) + ScalarType.prelude.flatMap(conversions(to:))
    }

    /// The built-ins that initialize `type`: a scalar type's conversions, and none for any other type.
    package static func initializers(of type: RayoType) -> [Builtin] {
        if case .scalar(let scalar) = type { conversions(to: scalar) } else { [] }
    }

    /// The conversions to `target`, from each scalar type it converts from.
    private static func conversions(to target: ScalarType) -> [Builtin] {
        ScalarType.prelude.filter(target.converts(from:)).map { .conversion(from: $0, to: target) }
    }

    /// Where the built-in's name lives in the prelude.
    package var name: BuiltinName {
        switch self {
        case .print: .function("print")
        case .conversion(_, let target): .initializer(of: .scalar(target))
        case .address: .function(Self.addressName)
        }
    }

    /// The prelude type the built-in initializes, or nil where it is no initializer.
    package var initializedType: RayoType? {
        guard case .initializer(let type) = name else { return nil }
        return type
    }

    /// The parameters, in order: a print borrows its unlabeled scalar, a conversion owns it, and `ptr(to:)` is lent
    /// its place.
    public var parameters: [FunctionParameter] {
        switch self {
        case .print(let scalar):
            [FunctionParameter(label: nil, convention: .borrowed, type: .scalar(scalar))]
        case .conversion(let scalar, _):
            [FunctionParameter(label: nil, convention: .owned, type: .scalar(scalar))]
        case .address(let pointee, let lent):
            [FunctionParameter(label: "to", convention: lent.convention, type: pointee)]
        }
    }

    public var result: RayoType {
        switch self {
        case .print: .void
        case .conversion(_, let target): .scalar(target)
        case .address(let pointee, _): .pointer(pointee)
        }
    }
}
