import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoSource

/// Checks moves, initialization, conflicting accesses and unread values in lowered functions.
public enum OwnershipChecker {
    /// Inserts lifetime ends into every body of a valid module. Throws the errors of all invalid bodies.
    public static func check(_ program: consuming IRModule) throws(OwnershipErrors) -> OwnershipCheckedModule {
        // Replace each body with its checked version, and go on past an error to find those of the other functions.
        var errors: [Diagnostic] = []
        for (id, body) in program.definedFunctions {
            do {
                program.bodies[id] = try check(PlaceTypes(body: body, types: program.types))
            } catch {
                errors += error.diagnostics
            }
        }

        // Refuse the module if any body failed, with the errors of all of them in source order.
        guard errors.isEmpty else {
            throw OwnershipErrors(errors.inSourceOrder)
        }
        return OwnershipCheckedModule(ir: consume program)
    }

    /// Throws the first category of errors in priority order, starting with invalid moves.
    private static func check(_ lowered: borrowing PlaceTypes) throws(OwnershipErrors) -> IRBody {
        // Reject illegal moves before tracking which places still have a value.
        let accesses = BodyAccesses(lowered.body)
        let moves = MoveChecker.errors(in: lowered, accesses: accesses)
        guard moves.isEmpty else {
            throw OwnershipErrors(moves)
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
            throw OwnershipErrors(missing)
        }

        // Look for conflicts only where initialization has no error, so one misused local isn't reported twice.
        let conflicts = exclusivity.conflicts()
        guard conflicts.isEmpty else {
            throw OwnershipErrors(conflicts)
        }

        // Look for unread values last, in a body with no other mistake. Most bodies leave none.
        let unread = unreadValues(in: places, effects: effects, uses: uses, accesses: accesses) { retired }
        guard !unread.isEmpty else {
            return retired
        }

        // Report each that no run on another target reads either.
        let stores = UnusedValueChecker.storeRanges(in: places.body, effects: effects)
        let unreadEverywhere = withoutReadsOnOtherTargets(unread, of: lowered, storing: stores, accesses: accesses)
        guard unreadEverywhere.isEmpty else {
            throw OwnershipErrors(unreadEverywhere)
        }
        return retired
    }

    /// Leaves out each of `errors` whose value a run on another target reads. The errors are for the values that no run
    /// on this target reads in the body of `lowered`, and `stores` holds where the source writes each place that one
    /// stores a value in.
    private static func withoutReadsOnOtherTargets(
        _ errors: consuming [Diagnostic],
        of lowered: borrowing PlaceTypes,
        storing stores: borrowing Set<SourceLocation>,
        accesses: borrowing BodyAccesses,
    ) -> [Diagnostic] {
        // Check the body as each other target runs it. A run that never makes a store has no say on its value.
        for body in OtherTargetBody.bodies(elsewhereOf: lowered.body, types: lowered.types) {
            let elsewhere = PlaceTypes(body: body, types: lowered.types)
            let (made, unread) = storesAndErrors(in: elsewhere, accesses: accesses)
            let skipped = (copy stores).subtracting(made)
            errors.removeAll { error in
                !unread.contains(error) && !(error.range.map(skipped.contains) ?? false)
            }
        }
        return errors
    }

    /// Where the source writes each place that some run through the body of `lowered` stores a value in, and the errors
    /// for the values that no run through it reads.
    private static func storesAndErrors(
        in lowered: borrowing PlaceTypes,
        accesses: borrowing BodyAccesses,
    ) -> (stores: Set<SourceLocation>, errors: Set<Diagnostic>) {
        // Work out what each destruction destroys, which the runs through this body decide.
        let places = PlaceTypes(body: DestructionResolver.resolved(lowered), types: lowered.types)
        let effects = BodyEffects(places.body)

        // Find the values that no code reads there.
        let errors = unreadValues(
            in: places,
            effects: effects,
            uses: laterUses(in: places, effects: effects, accesses: accesses),
            accesses: accesses,
        ) { [places, accesses = copy accesses] in
            LocalRetirements.written(into: places.body, accesses: accesses)
        }
        return (UnusedValueChecker.storeRanges(in: places.body, effects: effects), Set(errors))
    }

    /// The errors for the values that no code reads in the body of `places`, whose `effects` and later `uses` are
    /// given, where `retire` gives the same body with the end of each local written in.
    private static func unreadValues(
        in places: consuming PlaceTypes,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accesses: borrowing BodyAccesses,
        retire: () -> IRBody,
    ) -> [Diagnostic] {
        // A body that lends no name a place to change stores only in its locals, which the analysis so far covers.
        guard places.body.locals.contains(where: { $0.kind == .refVar }) else {
            return UnusedValueChecker.errors(in: places, effects: effects, uses: uses, accesses: accesses)
        }

        // The last value stored through such a name is read by other names, from where the name retires on.
        let retiredPlaces = PlaceTypes(body: retire(), types: places.types)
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
