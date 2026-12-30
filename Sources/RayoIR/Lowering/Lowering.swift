import RayoCheckedModule

/// Lowers a checked program to Rayo IR, one function body at a time. A function the checked program holds no body
/// for, since its body is tainted, has none in the IR either.
public enum Lowering {
    public static func lower(_ program: borrowing CheckedModule) -> IRModule {
        // Work out from the bodies what a call of each function may do through pointers.
        let pointers = PointerEffects(of: program)

        // Lower each body, which ends as the result type of its function says.
        var bodies: [FunctionID: IRBody] = [:]
        for (id, body) in program.bodies {
            let result = program.functions[id].result
            bodies[id] = lower(body, returning: result, calling: pointers, types: program.types)
        }

        // Retain module identity and function IDs for symbol emission, and the product for the runtime's entry point.
        return IRModule(
            name: program.name,
            types: program.types,
            functions: program.functions,
            bodies: bodies,
            pointers: pointers,
            product: program.product
        )
    }

    /// Lowers `body`, the body of a function whose result type is `result`, where `pointers` says what each call may do
    /// through pointers, and `types` holds the program's types.
    static func lower(
        _ body: borrowing CheckedBody,
        returning result: borrowing RayoType,
        calling pointers: consuming PointerEffects,
        types: consuming TypeTable,
    ) -> IRBody {
        let builder = FunctionBuilder(locals: body.locals.map(IRLocal.init))
        return FunctionLowering(builder: builder, calling: pointers, types: types)
            .body(of: body.statements, returning: result)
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
            .parameter,
            .deinitSelf,
            .initSelf:
            // A hidden local that owns its value is a temporary, as the locals that hold a range's bounds are.
            if let name = local.name {
                .source(name: name, kind: local.kind, type: local.type, range: local.range)
            } else {
                .temporary(local.type)
            }
        }
    }
}
