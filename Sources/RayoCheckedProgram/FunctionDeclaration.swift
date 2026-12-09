/// What a program declares of a function: how a call reaches it, and what kind of function it is.
public struct FunctionDeclaration: Equatable, Sendable {
    /// The function's name and parameters, such as `f(_: Int)`, which an error shows it by, and which no other
    /// function of its module has.
    public var name: String
    /// The module that declares the function: `main` for a program's own functions, and `std` for std's.
    public var module: ModuleName
    /// The parameters, in order.
    public var parameters: [FunctionParameter]
    public var result: RayoType
    public var kind: FunctionKind
    /// What the function is declared in: its module, or the body of a struct.
    public var owner: FunctionOwner

    public init(
        name: String, module: ModuleName, parameters: [FunctionParameter], result: RayoType, kind: FunctionKind,
        owner: FunctionOwner,
    ) {
        self.name = name
        self.module = module
        self.parameters = parameters
        self.result = result
        self.kind = kind
        self.owner = owner
    }

    /// The name qualified by the module, such as `main.f(_: Int)`, which no other function of the program has.
    public var qualifiedName: String {
        module.qualifying(name)
    }

    /// The name before the parameters, which holds a struct's function's struct, such as `f` or `Enemy.boss`.
    public var baseName: String {
        String(name.prefix { $0 != "(" })
    }

    /// The name the function's own declaration writes, without its struct's, such as `f`, or `boss` for
    /// `Enemy.boss`.
    public var ownName: String {
        switch owner {
        case .module: baseName
        case .staticFunction(let id), .method(let id): String(baseName.dropFirst(id.name.count + 1))
        }
    }

    /// Whether the function takes parameters of the types `other`'s take, each as `other` takes it, and returns its
    /// result type, whatever either names itself and its parameters.
    public func takesAndReturnsTypes(of other: FunctionDeclaration) -> Bool {
        result == other.result && parameters.map(\.type) == other.parameters.map(\.type)
            && parameters.map(\.convention) == other.parameters.map(\.convention)
    }

    /// The name of a function called `base`, spelling each parameter's label, convention and type: `f(_: &Int)`.
    public static func name(_ base: String, parameters: [FunctionParameter]) -> String {
        name(base, parameters: parameters.map { (label: $0.label, type: $0.convention.spelling(of: $0.type)) })
    }

    /// The name of a function called `base`, given each parameter's label and its type as already spelled, such as
    /// `&Int`.
    public static func name(_ base: String, parameters: [(label: String?, type: String)]) -> String {
        let parameterList = parameters.map { "\($0.label ?? "_"): \($0.type)" }.joined(separator: ", ")
        return "\(base)(\(parameterList))"
    }
}

/// What kind of function a declaration declares.
public enum FunctionKind: Equatable, Sendable {
    /// A function the source writes.
    case written
    /// A struct's primary initializer, which the struct declares with no body: it takes each field's value, owned,
    /// in the order the struct declares its fields, and makes the struct of them.
    case primaryInitializer(StructID)
    /// A C function that the program declares with `extern(c)` and a linked library defines. Calls reach it by its C
    /// name, `symbol`, in the target's C calling convention, and pass it only integers, Bools and pointers. Two
    /// modules may each declare a C function of one symbol, with the same types, which is one function to C.
    case external(symbol: String)

    /// The words the program's text starts the declaration with: `func` for a function the source writes, `init` for
    /// a primary initializer, and, for a C function, `extern(c, "symbol") func`, which states its symbol, since no
    /// rule gives it from the function's name.
    public var keyword: String {
        switch self {
        case .written: "func"
        case .primaryInitializer: "init"
        case .external(let symbol): "extern(c, \"\(symbol)\") func"
        }
    }
}
