public import RayoDiagnostics

/// What declares a local, which decides whether it may change.
public enum LocalKind: Equatable, Sendable {
    /// A local assigned at most once on each path, its declaration's value included.
    case `let`
    /// A `ref let`, which borrows a place read-only: it sees the place's value without owning it, so it gives up no
    /// value, and the place can't change or move while the local is used.
    case refLet
    /// A name that a `when` or a `for` lends a part of its subject for change, which the subject still owns.
    case refVar
    /// A local assigned any number of times.
    case `var`
    /// A name that owns a part taken out of a larger value, such as an enum's payload, or a value that a loop
    /// hands out. It can change in place but cannot be rebound.
    case ownedPart
    /// A parameter, which holds the caller's argument as its convention takes it.
    case parameter(ParameterConvention)
    /// The `self` of a `deinit`: a parameter that owns the value being destroyed. It neither changes nor moves as a
    /// whole, and code may move its fields out.
    case deinitSelf
    /// The `self` of an initializer, which holds the value that the initializer makes. It holds none until the maker
    /// gives it one, once on each path, and changes and moves as a `var` does from then on.
    case initSelf(madeBy: SelfMaker)

    /// The word the program's text starts the local's declaration with.
    public var keyword: String {
        switch self {
        case .let:
            "let"
        case .refLet:
            "ref"
        case .refVar:
            "ref var"
        case .var:
            "var"
        case .ownedPart:
            "part"
        case .initSelf:
            "made"
        case .parameter,
            .deinitSelf:
            "param"
        }
    }

    /// How the local takes the caller's argument, or nil where it is no parameter.
    public var parameterConvention: ParameterConvention? {
        switch self {
        case .parameter(let convention):
            convention
        // The value being destroyed has no other owner.
        case .deinitSelf:
            .owned
        case .let,
            .refLet,
            .refVar,
            .var,
            .ownedPart,
            .initSelf:
            nil
        }
    }

    /// Whether the local holds a shared reference: a `ref let` or a borrowing parameter.
    public var holdsSharedReference: Bool {
        switch self {
        case .refLet,
            .parameter(.borrowed):
            true
        case .let,
            .var,
            .refVar,
            .ownedPart,
            .parameter(.owned),
            .parameter(.mutable),
            .deinitSelf,
            .initSelf:
            false
        }
    }

    /// Whether the local is a name for a place that its declaration refers to, rather than the holder of a value.
    public var refersToPlace: Bool {
        switch self {
        case .refLet,
            .refVar:
            true
        case .let,
            .var,
            .ownedPart,
            .parameter,
            .deinitSelf,
            .initSelf:
            false
        }
    }

    /// Whether the local holds a value of its own, which ends with it where nothing takes it.
    var ownsValue: Bool {
        switch self {
        case .let,
            .var,
            .ownedPart,
            .parameter(.owned),
            .deinitSelf,
            .initSelf:
            true
        case .refLet,
            .refVar,
            .parameter(.borrowed),
            .parameter(.mutable):
            false
        }
    }

    /// `type` as the source declares the local with it: after the reference a parameter takes where the local is one
    /// that borrows its argument, and on its own otherwise.
    public func spelling(of type: RayoType) -> String {
        parameterConvention?.spelling(of: type) ?? "\(type)"
    }
}
