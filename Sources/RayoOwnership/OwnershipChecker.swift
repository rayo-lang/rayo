import RayoCheckedModule
import RayoDiagnostics
import RayoIR

/// Checks moves, initialization, conflicting accesses and unread values in lowered functions.
public enum OwnershipChecker {
    /// Inserts lifetime ends into every body of a valid module, and returns it with the errors and warnings of all
    /// bodies in source order. Where any of them is an error, there is no module.
    public static func check(
        _ program: consuming IRModule,
    ) -> (module: OwnershipCheckedModule?, diagnostics: [Diagnostic]) {
        // Replace each valid body with its checked version, and go on past an error to find those of the others.
        var diagnostics: [Diagnostic] = []
        for (id, body) in program.definedFunctions {
            let checked = check(PlaceTypes(body: body, types: program.types))
            diagnostics += checked.diagnostics
            if let body = checked.body {
                program.bodies[id] = body
            }
        }

        // Refuse the module if any body failed. A warning leaves every body checked.
        guard !diagnostics.containsError else {
            return (nil, diagnostics.inSourceOrder)
        }
        return (OwnershipCheckedModule(ir: consume program), diagnostics.inSourceOrder)
    }

    /// The body with its lifetime ends and the warnings about it, or no body and the first category of errors in
    /// priority order, starting with invalid moves. Unread values come last, errors and warnings together.
    private static func check(_ lowered: borrowing PlaceTypes) -> (body: IRBody?, diagnostics: [Diagnostic]) {
        // Reject illegal moves before tracking which places still have a value.
        let accesses = BodyAccesses(lowered.body)
        let moves = MoveChecker.errors(in: lowered, accesses: accesses)
        guard moves.isEmpty else {
            return (nil, moves)
        }

        // Work out what each destruction destroys, which the checks after this one take as the body has it.
        let places = PlaceTypes(body: DestructionResolver.resolved(lowered), types: lowered.types)

        // Share the original body's access information and backward analysis.
        let effects = BodyEffects(places.body)
        let uses = laterUses(in: places, effects: effects, accesses: accesses)
        let exclusivity = ExclusivityChecker(copy places, effects: effects, uses: uses, accesses: accesses)

        // An access end uses its local. Insert those ends before deciding when locals retire.
        let retired = LocalRetirements.written(into: exclusivity.bodyWithEnds(), accesses: accesses)

        // Check initialization on the rewritten body, where the paths that meet at a join agree on each local no later
        // code uses. So a join costs only the locals still in use, however deep a nest is.
        let missing = InitializationChecker.errors(
            in: PlaceTypes(body: retired, types: places.types),
            accesses: accesses,
        )
        guard missing.isEmpty else {
            return (nil, missing)
        }

        // Look for conflicts only where initialization has no error, so one misused local isn't reported twice.
        let conflicts = exclusivity.conflicts()
        guard conflicts.isEmpty else {
            return (nil, conflicts)
        }

        // Look for unread values last, in a body with no other mistake. An unread parameter is only a warning, so a
        // body with nothing else unread passes.
        let unread = unreadValues(in: places, retiredAs: retired, effects: effects, uses: uses, accesses: accesses)
        return (unread.containsError ? nil : retired, unread)
    }

    /// The errors and warnings for the values that no code reads in the body of `places`, whose `effects` and later
    /// `uses` are given, where `retired` is the same body with the end of each access and local written in.
    private static func unreadValues(
        in places: consuming PlaceTypes,
        retiredAs retired: consuming IRBody,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accesses: borrowing BodyAccesses,
    ) -> [Diagnostic] {
        // A body that lends no name a place to change stores only in its locals, which the analysis so far covers.
        guard places.body.locals.contains(where: { $0.kind == .refVar }) else {
            return UnusedValueChecker.errors(in: places, effects: effects, uses: uses, accesses: accesses)
        }

        // The last value stored through such a name is read by other names, from where the name retires on.
        let retiredPlaces = PlaceTypes(body: retired, types: places.types)
        let retiredEffects = BodyEffects(retiredPlaces.body)
        return UnusedValueChecker.errors(
            in: retiredPlaces,
            effects: retiredEffects,
            uses: laterUses(in: retiredPlaces, effects: retiredEffects, accesses: accesses),
            accesses: accesses
        )
    }

    /// What the code after each point of the body of `places` uses.
    private static func laterUses(
        in places: borrowing PlaceTypes,
        effects: borrowing BodyEffects,
        accesses: borrowing BodyAccesses,
    ) -> DataflowResults<AccessUseState> {
        DataflowSolver.solve(
            from: AccessUseState(endOf: places.body, accessCount: accesses.capacity),
            through: places.body,
            effects: copy effects,
            knowing: LivenessState.Function(places: copy places, accesses: copy accesses)
        )
    }
}
