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

    /// Follows calls, and the `deinit`s that destroy the values of a body, across module boundaries, visiting each body
    /// once.
    private func functions(reachedFrom roots: consuming [FunctionID]) -> Set<FunctionID> {
        // Take each function that waits, and add those its body calls or destroys its values with.
        var reached: Set<FunctionID> = []
        var called = CalledFunctions(unvisited: consume roots, deinits: ReachedDeinits(among: functions, of: types))
        while let id = called.unvisited.popLast() {
            guard reached.insert(id).inserted, let body = bodies[id] else {
                continue
            }
            for local in body.locals {
                called.deinits.add(destroying: local.type)
            }
            body.walk(&called)
            called.unvisited += called.deinits.takeFound()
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

/// The functions that each walked body reaches, leaving out built-ins, until their own bodies are walked.
private struct CalledFunctions: BodyVisitor, ~Copyable {
    var unvisited: [FunctionID]
    /// Those that destroy the values the bodies hold.
    var deinits: ReachedDeinits

    mutating func visit(_ statement: borrowing CheckedStmt) {}

    mutating func visit(_ expression: borrowing CheckedExpr) {
        if deinits.canFindAny {
            deinits.add(destroying: expression.type)
        }
        if case .call(.function(let id), _) = expression.kind {
            unvisited.append(id)
        }
    }
}
