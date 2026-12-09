extension CheckedProgram {
    /// The program without the functions that no run of it reaches: it keeps `main`, the laws where `keepingLaws`
    /// says, and each function that a kept body calls, whichever module declares it, and drops the rest. A library,
    /// which has no `main`, keeps only its laws, where they are kept. A program whose laws are dropped has none.
    public func withoutUnreachedFunctions(keepingLaws: Bool = false) -> CheckedProgram {
        // `main` is reached, and so is each law a verification starts at, and each function a reached body calls.
        var reached: Set<FunctionID> = []
        var unvisited = (main.map { [$0] } ?? []) + (keepingLaws ? laws : [])
        while let id = unvisited.popLast() {
            guard reached.insert(id).inserted else { continue }
            bodies[id]?.statements.forEach { $0.addCalledFunctions(to: &unvisited) }
        }

        var program = self
        for id in functions.ids where !reached.contains(id) {
            program.functions.drop(id)
        }
        program.bodies = bodies.filter { reached.contains($0.key) }
        program.laws = keepingLaws ? laws : []
        return program
    }
}

private extension CheckedStmt {
    /// Adds to `called` each function that a call in the statement reaches, leaving out built-ins. Each part of the
    /// code adds to one list, in place of returning its own, which keeps the walk linear in how deep code nests.
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch self {
        case .expression(let value), .returnStmt(let value?), .binding(_, _, let value?):
            value.addCalledFunctions(to: &called)
        case .assign(let place, let value), .compoundAssign(let place, _, let value):
            place.addCalledFunctions(to: &called)
            value.addCalledFunctions(to: &called)
        case .whileStmt(let condition, _, let body):
            condition.addCalledFunctions(to: &called)
            body.forEach { $0.addCalledFunctions(to: &called) }
        case .returnStmt(nil), .binding(_, _, nil), .otherTargetReads, .breakStmt, .continueStmt:
            break
        }
    }
}

private extension CheckedExpr {
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch kind {
        case .integerLiteral, .boolLiteral:
            break
        case .place(let place, _), .copy(let place), .consume(let place), .arrayCount(let place, _):
            place.addCalledFunctions(to: &called)
        case .unary(_, let operand), .filledArray(let operand):
            operand.addCalledFunctions(to: &called)
        case .binary(_, let left, let right):
            left.addCalledFunctions(to: &called)
            right.addCalledFunctions(to: &called)
        case .call(let callee, let arguments, _):
            switch callee {
            case .function(let id): called.append(id)
            case .builtin: break
            }
            arguments.forEach { $0.addCalledFunctions(to: &called) }
        case .if(let condition, let then, let otherwise):
            condition.addCalledFunctions(to: &called)
            then.addCalledFunctions(to: &called)
            otherwise.addCalledFunctions(to: &called)
        case .block(let statements, let value):
            statements.forEach { $0.addCalledFunctions(to: &called) }
            value.addCalledFunctions(to: &called)
        case .arrayLiteral(let elements):
            elements.forEach { $0.addCalledFunctions(to: &called) }
        }
    }
}

private extension CheckedBranch {
    func addCalledFunctions(to called: inout [FunctionID]) {
        statements.forEach { $0.addCalledFunctions(to: &called) }
        value?.addCalledFunctions(to: &called)
    }
}

private extension CheckedPlace {
    /// Adds the functions that naming the place calls: in the value its root lies in, and in its elements' indices.
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch root {
        case .temporary(let value), .pointee(let value, _): value.addCalledFunctions(to: &called)
        case .local: break
        }
        for case .element(let index, _, _) in steps {
            index.addCalledFunctions(to: &called)
        }
    }
}

private extension CheckedArgument {
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch self {
        case .borrowed(let value), .owned(let value): value.addCalledFunctions(to: &called)
        case .mutable(let place): place.addCalledFunctions(to: &called)
        }
    }
}
