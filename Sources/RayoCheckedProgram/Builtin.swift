/// A function of the prelude whose code the compiler gives, in place of a body written in Rayo. `ptr(to:)` and a
/// pointer's methods take values of any type, and every other built-in takes scalar types, so a new scalar type gets
/// its built-ins from `scalarBuiltins` with no new case.
public enum Builtin: Hashable, Sendable {
    /// `T(_: U)`, which gives a value of the type `from`, `U`, as a value of the type `to`, `T`. A value that `to`
    /// can't hold panics where overflow checks are on, and keeps the low bits that fit where they are off.
    case conversion(from: ScalarType, to: ScalarType)
    /// `ptr(to:)`, which gives the address of the place of type `of` that its argument lends as `lent` says: shared,
    /// or for change.
    case address(of: RayoType, lent: AddressLend)
    /// `advanced(by:)` of a pointer to a value of type `of`, which gives the pointer `n` such values further on.
    case advanced(of: RayoType)
    /// `distance(to:)` of a pointer to a value of type `of`, which gives how many such values lie from the pointer to
    /// the other, an Int that rounds toward zero. A distance that `Int` can't hold panics where overflow checks are
    /// on, and wraps where they are off.
    case distance(of: RayoType)
    /// `cast(to: T.self)` of a pointer to a value of type `from`, which gives a pointer to a value of type `to`, `T`,
    /// at the same address.
    case cast(from: RayoType, to: RayoType)
    /// `assert(_:)`, which panics where its Bool is false. A verifier proves that no input to a law makes it panic.
    case assert
    /// `assume(_:)`, which a run ignores, and which limits a verifier to the inputs that make its Bool true.
    case assume

    /// The name a call writes to reach `ptr(to:)`.
    public static let addressName = "ptr"
    /// The name a call writes to reach a pointer's `advanced(by:)`.
    public static let advancedName = "advanced"
    /// The name a call writes to reach a pointer's `distance(to:)`.
    public static let distanceName = "distance"
    /// The name a call writes to reach a pointer's `cast(to:)`.
    public static let castName = "cast"

    /// The built-ins that check a Bool, as a law asserts and assumes conditions.
    public static let conditionChecks: [Builtin] = [.assert, .assume]

    /// The built-ins that take scalar types: each type's conversions, from each type in turn.
    public static var scalarBuiltins: [Builtin] {
        ScalarType.prelude.flatMap(conversions(to:))
    }

    /// The built-ins that initialize `type`: a scalar type's conversions, and none for any other type.
    public static func initializers(of type: RayoType) -> [Builtin] {
        if case .scalar(let scalar) = type { conversions(to: scalar) } else { [] }
    }

    /// The conversions to `target`, from each scalar type it converts from.
    private static func conversions(to target: ScalarType) -> [Builtin] {
        ScalarType.prelude.filter(target.converts(from:)).map { .conversion(from: $0, to: target) }
    }

    /// Where the built-in's name lives in the prelude.
    public var name: BuiltinName {
        switch self {
        case .conversion(_, let target): .initializer(of: .scalar(target))
        case .address: .function(Self.addressName)
        case .advanced: .method(Self.advancedName)
        case .distance: .method(Self.distanceName)
        case .cast: .method(Self.castName)
        case .assert: .function("assert")
        case .assume: .function("assume")
        }
    }

    /// The prelude type the built-in initializes, or nil where it is no initializer.
    public var initializedType: RayoType? {
        guard case .initializer(let type) = name else { return nil }
        return type
    }

    /// The parameters, in order: a conversion owns its unlabeled scalar, `ptr(to:)` is lent its place, and a method
    /// owns the pointer it is called on, then its own arguments. A cast's type is no value, so the cast takes the
    /// pointer alone.
    public var parameters: [FunctionParameter] {
        switch self {
        case .conversion(let scalar, _):
            [FunctionParameter(label: nil, convention: .owned, type: .scalar(scalar))]
        case .address(let pointee, let lent):
            [FunctionParameter(label: "to", convention: lent.convention, type: pointee)]
        case .advanced(let pointee):
            [
                FunctionParameter(label: nil, convention: .owned, type: .pointer(pointee)),
                FunctionParameter(label: "by", convention: .owned, type: .int),
            ]
        case .distance(let pointee):
            [
                FunctionParameter(label: nil, convention: .owned, type: .pointer(pointee)),
                FunctionParameter(label: "to", convention: .owned, type: .pointer(pointee)),
            ]
        case .cast(let pointee, _):
            [FunctionParameter(label: nil, convention: .owned, type: .pointer(pointee))]
        case .assert, .assume:
            [FunctionParameter(label: nil, convention: .owned, type: .bool)]
        }
    }

    public var result: RayoType {
        switch self {
        case .conversion(_, let target): .scalar(target)
        case .address(let pointee, _), .advanced(let pointee), .cast(_, let pointee): .pointer(pointee)
        case .distance: .int
        case .assert, .assume: .void
        }
    }

    /// What a call of the built-in may do through pointers.
    public var pointers: CallPointers {
        switch self {
        // `ptr(to:)` keeps the address it gives back, and follows no pointer.
        case .address: CallPointers(mayChangePointees: false, mayKeepLentAddresses: true)
        // No other built-in follows a pointer or keeps an address: a pointer's method only computes with the address
        // it is given.
        case .conversion, .advanced, .distance, .cast, .assert, .assume: .none
        }
    }
}
