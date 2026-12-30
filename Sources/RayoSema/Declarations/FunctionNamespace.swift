import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax

/// Where a function's name is declared. It decides which calls find the function by its bare name, and which one a call
/// takes when several fit it equally.
enum FunctionNamespace: Equatable {
    /// A module's own functions, among them the prelude's that it leaves free.
    case module
    /// The primary initializer of a struct, which a call reaches by the struct's name.
    case primaryInitializer(of: StructID)
    /// The static members of a type, which a call reaches through the type, and its own bodies by bare name.
    case staticMembers(of: RayoType)
    /// The methods of a type, each taking `self` as `receiver` says, which a call reaches through a value of the
    /// type, and the type's methods by bare name, on their own `self`.
    case methods(of: RayoType, receiver: ParameterConvention)
    /// The initializers of a type that are written in Rayo, whose `self` the given maker makes. A call reaches them by
    /// the type's name, and a struct's other initializers by `self.init`.
    case initializers(of: RayoType, makingSelfBy: SelfMaker)
    /// The `deinit` of a struct, which no call reaches: destroying a value of the struct runs it.
    case deinitializer(of: StructID)

    /// The type that the function is a member of, or nil for a module's function.
    var owner: RayoType? {
        switch self {
        case .module,
            .primaryInitializer:
            nil
        case .staticMembers(let type),
            .methods(let type, _),
            .initializers(let type, _):
            type
        case .deinitializer(let id):
            .named(.structure(id))
        }
    }

    /// How the function takes `self`, or nil where it has none.
    var receiver: ParameterConvention? {
        selfKind?.parameterConvention
    }

    /// The kind of local that the body's `self` is, or nil where the function has none.
    var selfKind: LocalKind? {
        switch self {
        case .module,
            .primaryInitializer,
            .staticMembers:
            nil
        case .methods(_, let receiver):
            .parameter(receiver)
        case .initializers(_, let maker):
            .initSelf(madeBy: maker)
        case .deinitializer:
            .deinitSelf
        }
    }

    /// What the checked program declares a function of the namespace in.
    var declaredOwner: FunctionOwner {
        switch self {
        case .module,
            .primaryInitializer:
            .module
        case .staticMembers(let type):
            .staticFunction(of: type)
        case .methods(let type, _):
            .method(of: type)
        case .initializers(let type, _):
            .initializer(of: type)
        case .deinitializer(let id):
            .deinitializer(of: id)
        }
    }

    /// The parameter that takes the value a method is called on, or a `deinit` destroys, as the checked program
    /// declares it: the first, labeled `self`. A function without a `self` has none.
    var receiverParameter: [FunctionParameter] {
        // Any other function takes only what it declares.
        guard let owner, let receiver else {
            return []
        }

        // It takes a value of its type, as its declaration says.
        return [FunctionParameter(label: Keyword.`self`.rawValue, convention: receiver, type: owner)]
    }

    /// How near a body that sees the namespace is to it, from 0 for the nearest: a type's methods are nearer to its
    /// own bodies than its static functions are, and those nearer than the module's functions. A type's initializers
    /// are all equally near, so how near they are never picks one of them.
    var nearness: Int {
        switch self {
        case .methods,
            .primaryInitializer,
            .initializers,
            .deinitializer:
            0
        case .staticMembers:
            1
        case .module:
            2
        }
    }
}
