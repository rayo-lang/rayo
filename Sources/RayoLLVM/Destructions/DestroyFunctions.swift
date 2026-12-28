import RayoCheckedModule
import RayoIR

/// The functions that destroy the values of a program, one for each type whose values some code destroys and that has
/// something to destroy. Each takes the address of a value, and every destruction of a value of its type calls it, so
/// the code for a type is written once.
struct DestroyFunctions {
    /// The body of each function, in the order in which the program first destroys a value of the type.
    private(set) var bodies: [(type: RayoType, body: IRBody)] = []
    private var seen: Set<RayoType> = []
    /// The module that emits the functions.
    private let module: ModuleName

    /// Finds the types whose values the bodies of `program` destroy, and those that destroying these destroys.
    init(for program: borrowing IRModule) {
        // Start from the program's own bodies.
        module = program.name
        for (_, body) in program.definedFunctions {
            add(typesDestroyedIn: body, of: program)
        }

        // Go on to what each function destroys itself, until none adds another.
        var next = 0
        while next < bodies.count {
            add(typesDestroyedIn: bodies[next].body, of: program)
            next += 1
        }
    }

    /// Adds a function for the type of each value that `body` destroys, where it has none yet.
    private mutating func add(typesDestroyedIn body: borrowing IRBody, of program: borrowing IRModule) {
        for block in body.blocks {
            for statement in block.statements {
                guard let type = statement.destroyedType(in: body, among: program.types),
                      program.types.needsDestroying(type), seen.insert(type).inserted else {
                    continue
                }
                bodies.append((type, .destroying(type, among: program.types, calling: program.functions)))
            }
        }
    }

    /// The parameter of the function that destroys a value of `type`: the place that holds the value.
    static func parameter(for type: consuming RayoType) -> FunctionParameter {
        FunctionParameter(label: "self", convention: .mutable, type: type)
    }

    /// The declaration of the function that destroys a value of `type`.
    func declaration(destroying type: consuming RayoType) -> FunctionDeclaration {
        FunctionDeclaration(
            ownName: Mangler.destroyName,
            module: module,
            parameters: [Self.parameter(for: type)],
            result: .void,
            kind: .written,
            owner: .module,
        )
    }
}

private extension Statement {
    /// The type of the values that the statement destroys in `body`, or nil where it destroys none.
    func destroyedType(in body: borrowing IRBody, among types: borrowing TypeTable) -> RayoType? {
        switch self {
        case .destroy(let destruction):
            destruction.place.type(in: body, types: types)
        case .drop(let elements, _):
            elements.next.type(in: body, types: types)
        case .compute,
            .declare,
            .retire,
            .begin,
            .end,
            .depend,
            .keepInUse,
            .displace:
            nil
        }
    }
}
