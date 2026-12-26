extension CheckedModule {
    /// The functions the product can call: those `main` reaches, or, since a library can have callers outside this
    /// build, each function it declares and those they reach.
    public var reachedFunctions: Set<FunctionID> {
        switch product {
        case .executable(let main):
            functions(reachedFrom: [main])
        case .library:
            functions(reachedFrom: ownFunctions)
        }
    }

    /// Keeps the functions the product can call.
    public func withoutUnreachedFunctions() -> CheckedModule {
        keeping(only: reachedFunctions)
    }

    /// Keeps every function the module declares, and those of its dependencies that they reach.
    public func withoutUnreachedDependencies() -> CheckedModule {
        keeping(only: functions(reachedFrom: ownFunctions))
    }

    private var ownFunctions: [FunctionID] {
        functions.ids.filter { functions[$0].module == name }
    }

    /// Follows calls across module boundaries, visiting each body once.
    private func functions(reachedFrom roots: consuming [FunctionID]) -> Set<FunctionID> {
        // Take each function that waits, and add those its body calls.
        var reached: Set<FunctionID> = []
        var unvisited = consume roots
        while let id = unvisited.popLast() {
            guard reached.insert(id).inserted else {
                continue
            }
            bodies[id]?.statements.forEach { $0.addCalledFunctions(to: &unvisited) }
        }
        return reached
    }

    private func keeping(only kept: consuming Set<FunctionID>) -> CheckedModule {
        // Drop the other functions and their bodies. Each kept function keeps its ID.
        var program = self
        program.functions.keep(only: kept)
        program.bodies = bodies.filter { kept.contains($0.key) }
        return program
    }
}

private extension CheckedStmt {
    /// Adds to `called` each function that a call in the statement reaches, leaving out built-ins. Each part of the
    /// code adds to one list, in place of returning its own, which keeps the walk linear in how deep code nests.
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch self {
        case .expression(let value),
            .returnStmt(let value?),
            .binding(_, _, let value?):
            value.addCalledFunctions(to: &called)
        case .assign(let place, let value),
            .compoundAssign(let place, _, let value):
            place.addCalledFunctions(to: &called)
            value.addCalledFunctions(to: &called)
        case .whileStmt(let condition, _, let body):
            condition.addCalledFunctions(to: &called)
            body.forEach { $0.addCalledFunctions(to: &called) }
        case .forStmt(let loop):
            loop.subject.addCalledFunctions(to: &called)
            loop.condition?.addCalledFunctions(to: &called)
            loop.body.forEach { $0.addCalledFunctions(to: &called) }
        case .scope(let statements):
            statements.forEach { $0.addCalledFunctions(to: &called) }
        case .returnStmt(nil),
            .binding(_, _, nil),
            .otherTargetReads,
            .breakStmt,
            .continueStmt:
            break
        }
    }
}

private extension LoopSubject {
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch self {
        case .range(let range):
            range.lower.addCalledFunctions(to: &called)
            range.upper.addCalledFunctions(to: &called)
        case .array(let array):
            array.value.addCalledFunctions(to: &called)
        }
    }
}

private extension CheckedExpr {
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch kind {
        case .integerLiteral, .floatLiteral, .boolLiteral:
            break
        case .place(let place, _),
            .copy(let place),
            .consume(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            place.addCalledFunctions(to: &called)
        case .unary(_, let operand),
            .filledArray(let operand):
            operand.addCalledFunctions(to: &called)
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            left.addCalledFunctions(to: &called)
            right.addCalledFunctions(to: &called)
        case .call(let callee, let arguments, _):
            switch callee {
            case .function(let id):
                called.append(id)
            case .builtin:
                break
            }
            arguments.forEach { $0.addCalledFunctions(to: &called) }
        case .if(let condition, let then, let otherwise):
            condition.addCalledFunctions(to: &called)
            then.addCalledFunctions(to: &called)
            otherwise.addCalledFunctions(to: &called)
        // The names of an arm only take parts of the subject, which calls nothing.
        case .match(let match):
            match.value.addCalledFunctions(to: &called)
            for arm in match.arms {
                arm.test.condition?.addCalledFunctions(to: &called)
                arm.body.addCalledFunctions(to: &called)
            }
        case .block(let statements, let value):
            statements.forEach { $0.addCalledFunctions(to: &called) }
            value?.addCalledFunctions(to: &called)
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
        case .temporary(let value),
            .pointee(let value, _):
            value.addCalledFunctions(to: &called)
        case .local:
            break
        }
        for case .element(let index, _, _) in steps {
            index.addCalledFunctions(to: &called)
        }
    }
}

private extension CheckedArgument {
    func addCalledFunctions(to called: inout [FunctionID]) {
        switch self {
        case .borrowed(let value),
            .owned(let value):
            value.addCalledFunctions(to: &called)
        case .mutable(let place):
            place.addCalledFunctions(to: &called)
        }
    }
}
