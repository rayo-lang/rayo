import RayoCheckedProgram

/// Where a function's name is declared. It decides which calls find the function by its bare name, and which one a call
/// takes when several fit it equally.
enum FunctionNamespace: Equatable {
    /// A module's own functions, among them the prelude's that it leaves free.
    case module
    /// The static members of a struct, which a call reaches through the struct, and its own bodies by bare name.
    case staticMembers(of: StructID)

    /// The struct whose body declares the function, or nil for a module's function.
    var owningStruct: StructID? {
        if case .staticMembers(let id) = self { id } else { nil }
    }

    /// The name a signature gives a function of the namespace called `name`, as a call through its struct writes it,
    /// such as `Enemy.grunt`.
    func signatureName(of name: String) -> String {
        owningStruct.map { "\($0.name).\(name)" } ?? name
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
