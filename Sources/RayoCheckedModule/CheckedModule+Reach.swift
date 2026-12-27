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
        var called = CalledFunctions(unvisited: consume roots)
        while let id = called.unvisited.popLast() {
            guard reached.insert(id).inserted else {
                continue
            }
            bodies[id]?.walk(&called)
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

/// The functions that the calls in each walked body reach, leaving out built-ins, until their own bodies are walked.
private struct CalledFunctions: BodyVisitor, ~Copyable {
    var unvisited: [FunctionID]

    mutating func visit(_ statement: borrowing CheckedStmt) {}

    mutating func visit(_ expression: borrowing CheckedExpr) {
        if case .call(.function(let id), _, _) = expression.kind {
            unvisited.append(id)
        }
    }
}
