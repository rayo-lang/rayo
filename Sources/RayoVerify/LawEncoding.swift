internal import RayoCheckedProgram
internal import RayoIR
internal import RayoSource

/// A law as a solver takes it: a script that defines a term for every value a run of the law computes from its
/// inputs, the inputs, and the checks, each a condition on the inputs under which a run fails.
struct LawEncoding: Sendable {
    /// A scalar part of an input to the law, under the name a report gives it, such as `p.x` or `a[2]`.
    struct Input: Sendable {
        var name: String
        var term: Term
        var type: ScalarType
    }

    var script: SMTScript
    var inputs: [Input]
    /// The checks, one for each operation that can fail, however many paths reach it, in the order a run first meets
    /// them.
    var checks: [Check]

    /// The law `id` of `program`, run on inputs a solver chooses, with every loop and call followed `bound` deep.
    init(law id: FunctionID, of program: IRProgram, bound: Int) throws(UnsupportedCode) {
        guard let body = program.bodies[id] else { preconditionFailure("a verified law has a body") }
        var machine = SymbolicMachine(program: program, bound: bound)

        // Each parameter is an input, which the solver may give any value of its type.
        var inputs: [Input] = []
        var arguments: [SymbolicValue] = []
        for (index, parameter) in program.functions[id].parameters.enumerated() {
            guard case .source(let name, _, _, let range) = body.locals[index] else {
                preconditionFailure("a parameter is a local the source declares")
            }
            arguments.append(try Self.input(named: name, of: parameter.type, at: range, in: &machine, adding: &inputs))
        }

        _ = try machine.run(id, on: arguments, under: .true, depth: 0)
        self.inputs = inputs
        checks = Self.merged(machine.checks, in: &machine.script)
        script = machine.script
    }

    /// An input named `name` of `type`, declared where the source names it at `range`, whose scalar parts are added
    /// to `inputs`.
    private static func input(
        named name: String, of type: RayoType, at range: SourceRange, in machine: inout SymbolicMachine,
        adding inputs: inout [Input],
    ) throws(UnsupportedCode) -> SymbolicValue {
        switch type {
        case .scalar(let scalar):
            let term = machine.script.declare(scalar == .bool ? .bool : .bitVector(width: scalar.bitWidth))
            inputs.append(Input(name: name, term: term, type: scalar))
            return .scalar(term)
        case .void:
            return .parts([])
        case .named:
            var fields: [SymbolicValue] = []
            for field in machine.program.types.fields(of: type) {
                fields.append(try input(named: "\(name).\(field.name)", of: field.type, at: range, in: &machine,
                                        adding: &inputs))
            }
            return .parts(fields)
        case .array(let count, let element):
            var elements: [SymbolicValue] = []
            for position in 0..<count {
                elements.append(try input(named: "\(name)[\(position)]", of: element, at: range, in: &machine,
                                          adding: &inputs))
            }
            return .parts(elements)
        case .pointer:
            throw UnsupportedCode("takes a pointer", at: range)
        }
    }

    /// `checks` with those of one reason at one place joined into one, which fails where any of them does, in the
    /// order a run first meets each place.
    private static func merged(_ checks: [Check], in script: inout SMTScript) -> [Check] {
        var order: [Key] = []
        var conditions: [Key: [Term]] = [:]
        for check in checks {
            let key = Key(reason: check.reason, range: check.range)
            if conditions[key] == nil { order.append(key) }
            conditions[key, default: []].append(check.condition)
        }
        return order.map { Check(reason: $0.reason, range: $0.range, condition: script.or(conditions[$0]!)) }
    }

    /// A reason for a check, at a place.
    private struct Key: Hashable {
        var reason: CheckReason
        var range: SourceRange
    }
}
