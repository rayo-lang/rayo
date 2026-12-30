/// A function's own name, parameter types, return type, and place in the program.
public struct FunctionDeclaration: Equatable, Sendable {
    /// The name alone, such as `boss` in `Enemy.boss`.
    public var ownName: String
    /// The program's functions belong to `main` and the standard library's to `std`.
    public var module: ModuleName
    /// Parameters appear in declaration order.
    public var parameters: [FunctionParameter]
    public var result: RayoType
    public var kind: FunctionKind
    /// The module or the type that the function is a member of.
    public var owner: FunctionOwner

    public init(
        ownName: consuming String,
        module: consuming ModuleName,
        parameters: consuming [FunctionParameter],
        result: consuming RayoType,
        kind: consuming FunctionKind,
        owner: consuming FunctionOwner,
    ) {
        self.ownName = ownName
        self.module = module
        self.parameters = parameters
        self.result = result
        self.kind = kind
        self.owner = owner
    }

    /// The name an error shows, such as `Enemy.boss(_: Int)`. Its parameters' labels and types tell overloads
    /// apart. A type has one `deinit` at most, so its name is the type's alone, as in `Torch.deinit`.
    public var name: String {
        if case .deinitializer = owner {
            owner.qualifying(ownName)
        } else {
            Self.name(owner.qualifying(ownName), parameters: parameters)
        }
    }

    /// The module of the type that the function is a member of, where that isn't the function's own module, as an
    /// extension's member may have it.
    public var extendedModule: ModuleName? {
        guard let declaring = owner.type?.module, declaring != module else {
            return nil
        }
        return declaring
    }

    /// The name used in checked and IR output to distinguish functions across modules and types, such as
    /// `main.Enemy.boss(_: Int)`. A member that another module adds to a type names the type's module too, as
    /// `main.std.Int.doubled(self: &Int)` does.
    public var qualifiedName: String {
        // Name the type's module where it isn't the function's.
        let name = extendedModule?.qualifying(name) ?? name

        // Mark a static function whose first label could be taken for a receiver's.
        if case .staticFunction = owner {
            return module.qualifying(name, staticFirstLabel: parameters.first?.label)
        }
        return module.qualifying(name)
    }

    /// Formats the name with each parameter's label, ownership, and type, as in `f(_: &Int)`.
    public static func name(_ base: borrowing String, parameters: borrowing [FunctionParameter]) -> String {
        name(base, parameters: parameters.map { (label: $0.label, type: $0.convention.spelling(of: $0.type)) })
    }

    /// Formats the name using the supplied type spellings, including any ownership markers.
    public static func name(
        _ base: borrowing String,
        parameters: borrowing [(label: String?, type: String)],
    ) -> String {
        let parameterList = parameters.map { "\($0.label ?? "_"): \($0.type)" }.joined(separator: ", ")
        return "\(base)(\(parameterList))"
    }
}

/// How the program provides a function's implementation.
public enum FunctionKind: Equatable, Sendable {
    /// The Rayo source defines the function body.
    case written
    /// The compiler builds the struct from owned arguments in field order.
    case primaryInitializer(StructID)
    /// The compiler builds an enum value from the case tag and any payload.
    /// Tags start at zero and follow declaration order, so moving a case can change its tag.
    case enumCase(StructID, tag: Int)
    /// A linked library provides the C function. Modules that declare the same C name and types share it.
    case external(symbol: String)

    /// The text that starts the printed declaration. For a C function, this includes its C name.
    public var keyword: String {
        switch self {
        case .written:
            "func"
        case .primaryInitializer:
            "init"
        case .enumCase:
            "case"
        case .external(let symbol):
            "extern(c, \"\(symbol)\") func"
        }
    }
}
