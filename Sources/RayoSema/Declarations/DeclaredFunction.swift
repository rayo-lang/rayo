import RayoCheckedModule
import RayoSyntax

/// A function that a module declares: the signature its calls are checked against, and where its body comes from.
struct DeclaredFunction {
    /// Where a function's body comes from, if it has one.
    enum Kind {
        /// A function declared in the source file.
        case function(FuncDecl)
        /// The struct's fields supply the initializer's parameters.
        case primaryInitializer(StructID)
        /// The case's payload supplies the parameters. Its position in the enum gives it a zero-based tag.
        case enumCase(StructID, tag: Int)

        /// Keeps the details needed to compile calls after type checking.
        var functionKind: FunctionKind {
            switch self {
            case .function(let declaration):
                switch declaration.implementation {
                case .body:
                    .written
                case .external:
                    .external(symbol: declaration.name)
                }
            case .primaryInitializer(let id):
                .primaryInitializer(id)
            case .enumCase(let id, let tag):
                .enumCase(id, tag: tag)
            }
        }
    }

    let signature: Signature
    let kind: Kind
}

/// A C function that a module declares: its signature, and its declaration as the source writes it.
struct CFunction {
    let id: FunctionID
    let signature: Signature
    let declaration: FuncDecl

    /// The declaration as the source writes it, without its parameters' names, such as `abs(_: CInt) -> CInt`.
    var spelling: String {
        // Spell the types as the source does.
        let parameters = declaration.parameters.map { (label: $0.label, type: $0.spelledType) }
        let result = declaration.result.map { " -> \($0.spelling)" } ?? ""

        // Join them to the name.
        return FunctionDeclaration.name(declaration.name, parameters: parameters) + result
    }
}
