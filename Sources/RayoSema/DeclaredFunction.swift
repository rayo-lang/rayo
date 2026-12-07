import RayoCheckedProgram
import RayoSyntax

/// A function as the checker declares it: what a call needs to know about it, and where its body comes from.
struct DeclaredFunction {
    /// Where a declared function's body comes from.
    enum Kind {
        /// A function the source writes, whose declaration holds its body.
        case written(FuncDecl)
        /// The primary initializer of a struct, which has no body.
        case primaryInitializer(StructID)
        /// A C function the source declares, whose body a linked library holds.
        case external(ExternFuncDecl)

        /// The kind the checked program gives the function.
        var functionKind: FunctionKind {
            switch self {
            case .written: .written
            case .primaryInitializer(let id): .primaryInitializer(id)
            // A C function's symbol is its C name, which the declaration writes.
            case .external(let declaration): .external(symbol: declaration.name)
            }
        }
    }

    var signature: Signature
    var kind: Kind
}
