import RayoCheckedProgram

/// Where a function's name is declared, which decides the calls that find it by its bare name, and which of several
/// that fit a call equally the call takes.
enum FunctionNamespace: Equatable {
    /// A module's own functions, among them the prelude's that it leaves free.
    case module
    /// The static members of a struct, which a call reaches through the struct, and its own bodies by bare name.
    case staticMembers(of: StructID)

    /// The struct whose body declares the function, or nil for a module's function.
    var owner: StructID? {
        if case .staticMembers(let id) = self { id } else { nil }
    }

    /// What the checked program declares a function of the namespace in.
    var declaredOwner: FunctionOwner {
        switch self {
        case .module: .module
        case .staticMembers(let id): .staticFunction(of: id)
        }
    }

    /// How near a body that sees the namespace is to it, from 0 for the nearest: a struct's static members are nearer
    /// to its own bodies than the module's functions are.
    var nearness: Int {
        switch self {
        case .staticMembers: 0
        case .module: 1
        }
    }
}
