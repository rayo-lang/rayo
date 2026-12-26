import RayoCheckedModule

/// Lowers a checked program to Rayo IR, one function body at a time. A function the checked program holds no body
/// for, since its body is tainted, has none in the IR either.
public enum Lowering {
    public static func lower(_ program: borrowing CheckedModule) -> IRModule {
        // Lower each body, which ends as the result type of its function says.
        var bodies: [FunctionID: IRBody] = [:]
        for (id, body) in program.bodies {
            bodies[id] = lower(body, returning: program.functions[id].result)
        }

        // Retain module identity and function IDs for symbol emission, and the product for the runtime's entry point.
        return IRModule(
            name: program.name,
            types: program.types,
            functions: program.functions,
            bodies: bodies,
            product: program.product
        )
    }

    /// Lowers `body`, the body of a function whose result type is `result`.
    static func lower(_ body: borrowing CheckedBody, returning result: borrowing RayoType) -> IRBody {
        let builder = FunctionBuilder(locals: body.locals.map(IRLocal.init))
        var lowering = FunctionLowering(builder: builder)
        lowering.lower(body.statements)
        return lowering.body(returning: result)
    }
}

private extension IRLocal {
    init(_ local: borrowing CheckedLocal) {
        self = switch local.kind {
        case .refLet:
            .reference(name: local.name, to: local.type, lent: .shared, range: local.range)
        case .refVar:
            .reference(name: local.name, to: local.type, lent: .mutable, range: local.range)
        case .let,
            .var,
            .ownedPart,
            .parameter:
            // A hidden local that owns its value is a temporary, as the locals that hold a range's bounds are.
            if let name = local.name {
                .source(name: name, kind: local.kind, type: local.type, range: local.range)
            } else {
                .temporary(local.type)
            }
        }
    }
}
