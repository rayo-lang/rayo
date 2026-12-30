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
    /// The static members of a struct, which a call reaches through the struct, and its own bodies by bare name.
    case staticMembers(of: StructID)
    /// The methods of a struct, each taking `self` as `receiver` says, which a call reaches through a value of the
    /// struct, and the struct's methods by bare name, on their own `self`.
    case methods(of: StructID, receiver: ParameterConvention)
    /// The initializers in the body of a struct or an enum, whose `self` the given maker makes. A call reaches them by
    /// the type's name, and a struct's other initializers by `self.init`.
    case initializers(of: StructID, makingSelfBy: SelfMaker)
    /// The `deinit` of a struct, which no call reaches: destroying a value of the struct runs it.
    case deinitializer(of: StructID)

    /// The struct whose body declares the function, or nil for a module's function.
    var owningStruct: StructID? {
        switch self {
        case .module,
            .primaryInitializer:
            nil
        case .staticMembers(let id),
            .methods(let id, _),
            .initializers(let id, _),
            .deinitializer(let id):
            id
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
        case .staticMembers(let id):
            .staticFunction(of: id)
        case .methods(let id, _):
            .method(of: id)
        case .initializers(let id, _):
            .initializer(of: id)
        case .deinitializer(let id):
            .deinitializer(of: id)
        }
    }

    /// The parameter that takes the value a method is called on, or a `deinit` destroys, as the checked program
    /// declares it: the first, labeled `self`. A function without a `self` has none.
    var receiverParameter: [FunctionParameter] {
        // Any other function takes only what it declares.
        guard let owner = owningStruct, let receiver else {
            return []
        }

        // It takes a value of its struct, as its declaration says.
        let type = RayoType.named(.structure(owner))
        return [FunctionParameter(label: Keyword.`self`.rawValue, convention: receiver, type: type)]
    }

    /// How near a body that sees the namespace is to it, from 0 for the nearest: a struct's methods are nearer to its
    /// own bodies than its static functions are, and those nearer than the module's functions.
    var nearness: Int {
        switch self {
        case .methods,
            .initializers,
            .deinitializer:
            0
        case .staticMembers:
            1
        case .module,
            .primaryInitializer:
            2
        }
    }
}
