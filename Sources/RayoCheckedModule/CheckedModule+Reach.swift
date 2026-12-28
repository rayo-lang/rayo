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
        var destroyed: Set<StructID> = []
        var called = CalledFunctions(unvisited: consume roots, destroyed: DestroyedTypes(among: types))
        while let id = called.unvisited.popLast() {
            guard reached.insert(id).inserted, let body = bodies[id] else {
                continue
            }
            called.destroyed.add(ownedBy: body.locals)
            body.walk(&called)
            called.unvisited += deinits(destroying: called.destroyed.takeFound(), beyond: &destroyed)
        }
        return reached
    }

    /// The `deinit`s that destroying a value of each of `types` runs: its own, and those of the types it holds by
    /// value. Adds each type to `destroyed`, and goes into none that is there already.
    private func deinits(
        destroying types: consuming [StructID],
        beyond destroyed: inout Set<StructID>,
    ) -> [FunctionID] {
        var deinits: [FunctionID] = []
        var unvisited = consume types
        while let type = unvisited.popLast() {
            guard destroyed.insert(type).inserted else {
                continue
            }

            // Add its own `deinit`, then go on to the types it holds.
            if let deinitializer = functions.deinitializer(of: type) {
                deinits.append(deinitializer)
            }
            unvisited += self.types.typesDestroyed(withValueOf: type.index)
        }
        return deinits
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
    /// The types that the bodies destroy values of.
    var destroyed: DestroyedTypes

    mutating func visit(_ statement: borrowing CheckedStmt) {}

    mutating func visit(_ expression: borrowing CheckedExpr) {
        destroyed.add(madeBy: expression)
        if case .call(.function(let id), _) = expression.kind {
            unvisited.append(id)
        }
    }
}
