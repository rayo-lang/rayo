internal import RayoCheckedProgram
internal import RayoIR
internal import RayoSource

/// Runs a program's functions on symbolic values: each run takes every path through a function at once, and gives
/// its result as a term over the inputs. Each operation that could panic adds a check, the condition on the inputs
/// under which a run reaches it and it fails, and every loop and call is followed up to `bound` deep.
struct SymbolicMachine: Sendable {
    let program: IRProgram
    /// How many times a loop runs, and how deep calls nest, before the verifier stops following them.
    let bound: Int
    var script = SMTScript()
    /// The checks the runs have added, in the order they met them.
    private(set) var checks: [Check] = []
    /// Each function's body, unrolled, once a run has needed it.
    private var unrolled: [FunctionID: UnrolledBody] = [:]

    init(program: IRProgram, bound: Int) {
        self.program = program
        self.bound = bound
    }

    /// What a call gave: under which condition on the inputs it returns, the value it returns, and what each of its
    /// parameters holds when it does, which a `mutable` one's caller reads back.
    struct Outcome {
        var condition: Term
        var result: SymbolicValue
        var parameters: [SymbolicValue?]
    }

    /// Runs the function `id`, which has a body, on `arguments`, along paths that a run reaches under `condition`,
    /// `depth` calls deep.
    mutating func run(
        _ id: FunctionID, on arguments: [SymbolicValue], under condition: Term, depth: Int,
    ) throws(UnsupportedCode) -> Outcome {
        guard let body = program.bodies[id] else { preconditionFailure("the program calls a function with no body") }
        let graph = unrolledBody(of: id)

        // The entry holds the arguments in the parameters, which come first among the locals.
        var arriving: [[PathState]] = graph.order.map { _ in [] }
        var locals = [SymbolicValue?](repeating: nil, count: body.locals.count)
        for (index, argument) in arguments.enumerated() { locals[index] = argument }
        arriving[0] = [PathState(condition: condition, locals: locals, accesses: [:])]

        // Run each node once every path into it has arrived, and pass its state on along the edges out of it.
        var returns: [(state: PathState, value: SymbolicValue)] = []
        for (position, node) in graph.order.enumerated() where !arriving[position].isEmpty {
            var state = script.merge(arriving[position])
            arriving[position] = []
            let block = body.blocks[node.block.index]
            for statement in block.statements { try execute(statement, in: &state, of: body, depth: depth) }
            guard state.condition != .false else { continue }
            let leaving = try paths(leaving: block.terminator, from: state, of: body)
            for (edge, path) in zip(graph.edges[position], leaving.branches) {
                follow(edge, with: path, into: &arriving, of: body)
            }
            if let value = leaving.returned { returns.append((state, value)) }
        }
        return try outcome(of: returns, from: id, of: body)
    }

    /// The states a terminator passes on along its successors, in their order, and the value it returns, where it
    /// returns.
    private mutating func paths(
        leaving terminator: Terminator, from state: PathState, of body: IRBody,
    ) throws(UnsupportedCode) -> (branches: [PathState], returned: SymbolicValue?) {
        switch terminator {
        case .goto:
            return ([state], nil)
        case .branch(let operand, _, _):
            let taken = try value(of: operand, in: state, of: body).term
            var then = state
            var otherwise = state
            then.condition = script.and(state.condition, taken)
            otherwise.condition = script.and(state.condition, script.not(taken))
            return ([then, otherwise], nil)
        case .return(let operand):
            return ([], try operand.map { operand throws(UnsupportedCode) in
                try value(of: operand, in: state, of: body)
            } ?? .parts([]))
        case .unreachable:
            return ([], nil)
        }
    }

    /// Passes `state` along `edge`, unless no run takes it. An edge cut where a loop runs past the bound adds a check
    /// that no run takes it.
    private mutating func follow(_ edge: UnrolledBody.Edge, with state: PathState, into arriving: inout [[PathState]],
                                 of body: IRBody) {
        guard state.condition != .false else { return }
        switch edge {
        case .node(let target):
            arriving[target].append(state)
        case .cut(let header):
            checks.append(Check(reason: .loopBound(bound), range: Self.range(near: header, in: body),
                                condition: state.condition))
        }
    }

    /// What the function `id` gives, once `returns` hold each path that returns: where none does, no run returns, and
    /// the result is a value no run sees.
    private mutating func outcome(
        of returns: [(state: PathState, value: SymbolicValue)], from id: FunctionID, of body: IRBody,
    ) throws(UnsupportedCode) -> Outcome {
        guard let first = returns.first else {
            let result = try fresh(of: program.functions[id].result, at: Self.range(near: BlockID(index: 0), in: body))
            return Outcome(condition: .false, result: result, parameters: [])
        }

        let parameterCount = program.functions[id].parameters.count
        var merged = Outcome(condition: first.state.condition, result: first.value,
                             parameters: Array(first.state.locals.prefix(parameterCount)))
        for path in returns.dropFirst() {
            merged.result = script.choose(path.state.condition, path.value, merged.result)
            merged.parameters = zip(path.state.locals, merged.parameters).map { value, kept in
                guard let value, let kept else { return value ?? kept }
                return script.choose(path.state.condition, value, kept)
            }
            merged.condition = script.or([merged.condition, path.state.condition])
        }
        return merged
    }

    /// Adds a check that `failure` doesn't hold where a run reaches `state`, and narrows the state to where it
    /// doesn't, since a run where it holds panics there.
    mutating func check(_ reason: CheckReason, fails failure: Term, at range: SourceRange, in state: inout PathState) {
        let condition = script.and(state.condition, failure)
        if condition != .false { checks.append(Check(reason: reason, range: range, condition: condition)) }
        state.condition = script.and(state.condition, script.not(failure))
    }

    /// A value of `type` that the solver may choose freely, for a run the verifier no longer follows.
    mutating func fresh(of type: RayoType, at range: SourceRange) throws(UnsupportedCode) -> SymbolicValue {
        switch type {
        case .scalar(let scalar):
            .scalar(script.declare(scalar == .bool ? .bool : .bitVector(width: scalar.bitWidth)))
        case .void:
            .parts([])
        case .named, .array:
            .parts(try parts(of: type).map { part throws(UnsupportedCode) in try fresh(of: part, at: range) })
        case .pointer:
            throw UnsupportedCode("holds a pointer", at: range)
        }
    }

    /// The types of the parts of a value of `type`, a struct's fields or an array's elements, in order.
    func parts(of type: RayoType) -> [RayoType] {
        switch type {
        case .array(let count, let element): Array(repeating: element, count: count)
        default: program.types.fields(of: type).map(\.type)
        }
    }

    /// The function `id`'s body, unrolled up to the bound, which is unrolled once, the first time a run needs it.
    private mutating func unrolledBody(of id: FunctionID) -> UnrolledBody {
        if let graph = unrolled[id] { return graph }
        let graph = UnrolledBody(program.bodies[id]!, bound: bound)
        unrolled[id] = graph
        return graph
    }

    /// The place in the source nearest the start of `block`: that of the first operation it or a block it goes on to
    /// makes, as a loop's header goes on to its test.
    private static func range(near block: BlockID, in body: IRBody) -> SourceRange {
        var visited: Set<Int> = []
        var unvisited = [block.index]
        while !unvisited.isEmpty {
            let index = unvisited.removeFirst()
            guard visited.insert(index).inserted else { continue }
            if let range = body.blocks[index].firstRange { return range }
            unvisited += body.blocks[index].terminator.successors.map(\.index)
        }
        let start = SourceLocation(line: 1, column: 1, offset: 0)
        return SourceRange(start, start)
    }
}

private extension BasicBlock {
    /// Where the source makes the block's first operation that it names a place for, if any.
    var firstRange: SourceRange? {
        for case .compute(_, _, let range) in statements { return range }
        if case .branch(.read(_, let range), _, _) = terminator { return range }
        return nil
    }
}
