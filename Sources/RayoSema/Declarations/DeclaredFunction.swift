import RayoCheckedModule
import RayoSource
import RayoSyntax

/// A function that a module declares: the signature its calls are checked against, and where its body comes from.
struct DeclaredFunction {
    /// Where a function's body comes from, if it has one.
    enum Kind {
        /// A function declared in the source file.
        case function(FuncDecl)
        /// An initializer that a type's body declares.
        case initializer(InitDecl)
        /// The `deinit` that a type's body declares.
        case deinitializer(DeinitDecl)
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
                    .external(symbol: declaration.name.withoutBackticks)
                }
            case .initializer,
                .deinitializer:
                .written
            case .primaryInitializer(let id):
                .primaryInitializer(id)
            case .enumCase(let id, let tag):
                .enumCase(id, tag: tag)
            }
        }

        /// The body that the source writes, with what it declares around it, or nil where it writes none.
        var writtenBody: WrittenBody? {
            switch self {
            case .function(let declaration):
                switch declaration.implementation {
                case .body(let block):
                    WrittenBody(
                        block: block,
                        parameters: declaration.parameters,
                        nameRange: declaration.identifier.location,
                    )
                case .external:
                    nil
                }
            case .initializer(let declaration):
                WrittenBody(
                    block: declaration.body,
                    parameters: declaration.parameters,
                    nameRange: declaration.keyword,
                )
            case .deinitializer(let declaration):
                WrittenBody(block: declaration.body, parameters: [], nameRange: declaration.keyword)
            // The compiler builds the value from the arguments.
            case .primaryInitializer,
                .enumCase:
                nil
            }
        }
    }

    let signature: Signature
    let kind: Kind
}

/// A body that the source writes for a function, an initializer or a `deinit`.
struct WrittenBody {
    let block: Block
    /// The parameters the declaration writes, which are among the body's first locals, beside its `self`.
    let parameters: [Param]
    /// Where the source names the function, or writes `init` or `deinit`.
    let nameRange: SourceLocation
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
