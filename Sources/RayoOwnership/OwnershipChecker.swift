import RayoCheckedModule
import RayoDiagnostics
import RayoIR

/// Checks moves, initialization, conflicting accesses and unread values in lowered functions.
public enum OwnershipChecker {
    /// Inserts lifetime ends into valid functions. Replaces each invalid body with diagnostics keyed by function ID.
    public static func check(_ program: consuming IRModule) -> (program: IRModule, errors: [FunctionID: [Diagnostic]]) {
        var errors: [FunctionID: [Diagnostic]] = [:]
        for (id, body) in program.definedFunctions {
            // Replace the original body with its checked version or remove it on failure.
            let places = PlaceTypes(body: body, types: program.types)
            let (ended, found) = check(places)
            program.bodies[id] = ended

            // Keep the order of operations for errors at the same source position.
            if !found.isEmpty {
                errors[id] = found.inSourceOrder
            }
        }
        return (consume program, consume errors)
    }

    /// Reports the first category of errors in priority order, starting with invalid moves.
    private static func check(_ places: consuming PlaceTypes) -> (body: IRBody?, errors: [Diagnostic]) {
        // Reject illegal moves before tracking which places still have a value.
        let moves = MoveChecker.errors(in: places)
        guard moves.isEmpty else {
            return (nil, moves)
        }

        // Share the original body's access information and backward analysis.
        let accesses = BodyAccesses(places.body)
        let effects = BodyEffects(places.body)
        let function = LivenessState.Function(places: copy places, accesses: accesses)
        let uses = DataflowSolver.solve(
            from: AccessUseState(in: function),
            through: places.body,
            effects: effects,
            knowing: function
        )
        let (ended, conflicts) = ExclusivityChecker.check(
            copy places,
            effects: effects,
            uses: uses,
            accesses: accesses
        )

        // An access end uses its local. Insert those ends before deciding when locals retire.
        let retired = LocalRetirements.written(into: ended, accesses: accesses)

        // Check the rewritten lifetimes first so a missing value takes priority over a conflict.
        let missing = InitializationChecker.errors(in: PlaceTypes(body: retired, types: places.types))
        guard missing.isEmpty else {
            return (nil, missing)
        }
        guard conflicts.isEmpty else {
            return (nil, conflicts)
        }

        // Only source stores can produce unread-value diagnostics.
        let unread = UnusedValueChecker.errors(
            in: places,
            effects: effects,
            uses: uses,
            accesses: accesses
        )
        guard unread.isEmpty else {
            return (nil, unread)
        }
        return (retired, [])
    }
}
