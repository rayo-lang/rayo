import RayoCheckedProgram

extension IRProgram {
    /// The program without the body of each function of `library` that no call reaches from another module's
    /// functions, directly or through the library's own. The later stages skip a function without a body, so a
    /// program compiles only the library code it calls.
    public func withoutUnreachedBodies(of library: ModuleName) -> IRProgram {
        // Every function of another module is reached, and so is each function a reached body calls.
        var reached = Set(functions.ids.filter { functions[$0].module != library })
        var unvisited = Array(reached)
        while let id = unvisited.popLast() {
            for callee in bodies[id]?.calledFunctions ?? [] where reached.insert(callee).inserted {
                unvisited.append(callee)
            }
        }

        var program = self
        program.bodies = bodies.filter { reached.contains($0.key) }
        return program
    }
}

private extension IRBody {
    /// The functions the body's calls reach, leaving out built-ins.
    var calledFunctions: [FunctionID] {
        blocks.flatMap(\.statements).compactMap { statement in
            guard case .compute(_, .call(.function(let id), _), _) = statement else { return nil }
            return id
        }
    }
}
