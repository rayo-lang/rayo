internal import RayoCheckedProgram
internal import RayoIR
internal import RayoSource

/// Calls: of the built-ins, which the verifier computes in place, and of the program's functions, which it follows
/// into, up to the bound's depth.
extension SymbolicMachine {
    /// The value a call of `callee` with `arguments` gives, which the source makes at `range`, `depth` calls deep.
    mutating func call(
        _ callee: Callee, passing arguments: [CallArgument], at range: SourceRange, in state: inout PathState,
        of body: IRBody, depth: Int,
    ) throws(UnsupportedCode) -> SymbolicValue {
        var values: [SymbolicValue] = []
        for argument in arguments { values.append(try value(of: argument, in: state, of: body)) }

        switch callee {
        case .builtin(let builtin):
            return try call(builtin, on: values, at: range, in: &state)
        case .function(let id):
            let outcome = try call(id, on: values, at: range, in: &state, depth: depth)
            writeBack(outcome, of: id, through: arguments, in: &state)
            return outcome.result
        }
    }

    /// What a call passes for one parameter: an operand's value, or the value at the place an access reaches.
    private mutating func value(
        of argument: CallArgument, in state: PathState, of body: IRBody,
    ) throws(UnsupportedCode) -> SymbolicValue {
        switch argument {
        case .operand(let operand):
            return try value(of: operand, in: state, of: body)
        case .access(let access):
            guard let place = state.accesses[access] else { preconditionFailure("the IR passes an unbegun access") }
            return read(place, in: state)
        }
    }

    /// The value `builtin` gives on `arguments`, which the source calls it with at `range`.
    private mutating func call(
        _ builtin: Builtin, on arguments: [SymbolicValue], at range: SourceRange, in state: inout PathState,
    ) throws(UnsupportedCode) -> SymbolicValue {
        switch builtin {
        // A conversion panics where its target can't hold the value, as it does where overflow checks are on.
        case .conversion(let source, let target):
            let converted = script.convert(arguments[0].term, from: source, to: target)
            check(.overflow, fails: converted.fails, at: range, in: &state)
            return .scalar(converted.value)

        case .assert:
            check(.assertionFailed, fails: script.not(arguments[0].term), at: range, in: &state)
            return .parts([])

        // An assumption narrows what follows to the runs that make it true.
        case .assume:
            state.condition = script.and(state.condition, arguments[0].term)
            return .parts([])

        case .address, .advanced, .distance, .cast:
            throw UnsupportedCode("uses a pointer", at: range)
        }
    }

    /// What a call of the function `id` on `arguments` gives, which the source makes at `range`. A primary initializer
    /// makes its struct of its arguments, a written function is followed into, and a C function can't be.
    private mutating func call(
        _ id: FunctionID, on arguments: [SymbolicValue], at range: SourceRange, in state: inout PathState, depth: Int,
    ) throws(UnsupportedCode) -> Outcome {
        let function = program.functions[id]
        switch function.kind {
        case .primaryInitializer:
            return Outcome(condition: state.condition, result: .parts(arguments), parameters: arguments)

        case .external(let symbol):
            throw UnsupportedCode("calls the C function '\(symbol)'", at: range)

        // A call past the bound's depth is one the verifier no longer follows, so it checks that no run makes it.
        case .written where depth >= bound:
            check(.callDepth(bound), fails: .true, at: range, in: &state)
            return Outcome(condition: .false, result: try fresh(of: function.result, at: range), parameters: [])

        case .written:
            let outcome = try run(id, on: arguments, under: state.condition, depth: depth + 1)
            state.condition = outcome.condition
            return outcome
        }
    }

    /// Stores back what each `mutable` parameter of the function `id` holds when the call returns, at the place the
    /// access its caller passed for it reaches.
    private mutating func writeBack(
        _ outcome: Outcome, of id: FunctionID, through arguments: [CallArgument], in state: inout PathState,
    ) {
        let parameters = program.functions[id].parameters
        for (index, argument) in arguments.enumerated() where parameters[index].convention == .mutable {
            guard case .access(let access) = argument, let place = state.accesses[access],
                  index < outcome.parameters.count, let value = outcome.parameters[index] else { continue }
            store(value, at: place, in: &state)
        }
    }
}
