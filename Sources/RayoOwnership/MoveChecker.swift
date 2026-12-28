import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoSource

/// Checks that each move takes a value from a place the program owns and can leave empty.
enum MoveChecker {
    /// Reports invalid moves in every block of the body of `places`, whose accesses `accesses` holds, including those
    /// no path reaches.
    static func errors(in places: borrowing PlaceTypes, accesses: borrowing BodyAccesses) -> [Diagnostic] {
        var errors: [Diagnostic] = []
        for block in places.body.blocks {
            block.forEachEffect { effect in
                // Only a move leaves its place without a value. A loop's next element comes out of an array that the
                // loop owns, whose counter says which elements it has left.
                guard case .move(let place, let range) = effect else {
                    return
                }
                forEachSource(ofMoveFrom: place, at: range, in: places, accesses: accesses) { source, range in
                    if let error = error(movingOutOf: source, at: range, in: places) {
                        errors.append(error)
                    }
                }
            }
        }

        // A single consuming match moves its subject on each path that selects an arm.
        guard errors.count > 1 else {
            return errors
        }
        var reported: Set<Diagnostic> = []
        return errors.filter { reported.insert($0).inserted }
    }

    /// Lends `visit` each place that a move out of `place` may take a value from, and where the source names it:
    /// `place` itself at `range`, or, where branches give up their values through it, the place that each consumes. A
    /// place that such a branch finds in what another branch only lends is that part of the lent value.
    private static func forEachSource(
        ofMoveFrom place: consuming Place,
        at range: consuming SourceLocation,
        in places: borrowing PlaceTypes,
        accesses: borrowing BodyAccesses,
        _ visit: borrowing (Place, SourceLocation) -> Void,
    ) {
        // Any other place gives up its own value.
        guard case .referent(let reference) = place.root,
              case .temporaryReference(_, isTaken: true) = places.body.locals[reference.index] else {
            visit(place, range)
            return
        }

        // Each branch gives up the value of the place it found.
        for access in accesses.accesses(locating: reference) {
            let consumed = Place(root: access.place.root, steps: access.place.steps + place.steps)
            forEachSource(ofMoveFrom: consumed, at: access.range, in: places, accesses: accesses, visit)
        }
    }

    /// The error for the move at `range` out of `place` where it can't give up its value, or nil where it can.
    private static func error(
        movingOutOf place: consuming Place,
        at range: consuming SourceLocation,
        in places: borrowing PlaceTypes,
    ) -> Diagnostic? {
        // A place that can give its value up allows the move. One that no local names lies at an address, and can't.
        let namingLocal = places.namingLocal(of: place)
        let holder = namingLocal?.holder ?? .pointee
        let entered = places.enteredTypes(by: place)
        let source = MoveSource(holder: holder, enteredTypes: entered, among: places.types)
        guard !source.allowsMove else {
            return nil
        }

        // The error says how to copy a value that can be copied.
        let remedy = remedy(forPart: place, in: places)
        guard let root = namingLocal else {
            return Diagnostic(.moveFromPointee(remedy: remedy), at: range)
        }

        // The error names what keeps the part, or the array that an element lies in.
        switch source.position {
        case .partOfDestroyed(let id):
            let part = places.shownName(of: place)
            return Diagnostic(.moveOutOfDestroyed(part: part, type: id.name, remedy: remedy), at: range)
        case .element:
            guard let innermost = place.steps.lastIndex(where: \.isElement) else {
                preconditionFailure("only a step into an array leads to an element")
            }
            let part = part(of: place, innermostElementAt: innermost, in: places)
            return Diagnostic(.moveFromElement(part: part, remedy: remedy), at: range)
        case .whole where holder == .local(.deinitSelf):
            return Diagnostic(.moveOfSelfInDeinit, at: range)
        case .whole,
            .part:
            break
        }

        // A place that a branch lends has no name here, since the source names it only in the branch. That is where a
        // 'copy' of all of it goes.
        if case .temporaryReference(let lent, _) = root {
            let isCopyable = places.types.copyability(of: lent) != .moveOnly
            return Diagnostic(.moveFromLentPlace(remedy: isCopyable ? .copy : remedy), at: range)
        }

        // Any other place that can't give its value up lies in a local of the source that doesn't own its value.
        guard let local = root.name, let kind = root.kind, let name = places.sourceName(of: place) else {
            preconditionFailure("a temporary owns its value, and a local of the source names each place inside it")
        }

        // The error names the whole local, or the part moved out of it as the source writes it.
        let part = place.steps.isEmpty ? nil : name
        return Diagnostic(code(movingOutOf: local, of: kind, part: part, remedy: remedy), at: range)
    }

    /// How code can copy the value at `place`, which can't move out.
    private static func remedy(forPart place: borrowing Place, in places: borrowing PlaceTypes) -> CopyRemedy {
        // A move-only value has no copy.
        guard places.types.copyability(of: places.type(of: place)) != .moveOnly else {
            return .none
        }

        // A `copy` takes a place that the source names. One at a pointer's address is named through the pointer.
        let namingLocal = places.namingLocal(of: place)
        let hasName = namingLocal == nil || namingLocal?.name != nil
        return hasName ? .copy : .copyFromName
    }

    /// The error for a move out of the local `local` of `kind`, which doesn't own its value, or out of `part` of it
    /// where that is given, which `remedy` ends.
    private static func code(
        movingOutOf local: consuming String,
        of kind: consuming LocalKind,
        part: consuming String?,
        remedy: consuming CopyRemedy,
    ) -> ErrorCode {
        switch kind {
        // A parameter that doesn't own its value can't give it up.
        case .parameter:
            part.map { .moveFieldFromParameter(field: $0, parameter: local, remedy: remedy) }
                ?? .moveFromParameter(name: local, remedy: remedy)
        // A reference can never give up the value it refers to.
        case .refLet,
            .refVar:
            part.map { .moveFieldFromReference(field: $0, local: local, remedy: remedy) }
                ?? .moveFromReference(name: local, remedy: remedy)
        case .let,
            .var,
            .ownedPart,
            .deinitSelf:
            preconditionFailure("a local that owns its value gives it up")
        }
    }

    /// What `place` takes out of an element, named by the innermost array that the source names on the way to it. Its
    /// innermost element is at step `innermost`.
    private static func part(
        of place: borrowing Place,
        innermostElementAt innermost: consuming Int,
        in places: borrowing PlaceTypes,
    ) -> ElementPart {
        // The source names an array only up to its first element at an index a local holds, so that element is the
        // one named where there is one.
        let depth = place.steps.firstIndex(where: \.isAtIndexInLocal) ?? innermost
        let array = places.sourceName(of: place.prefix(depth))

        // The place is the element, or a part inside it that the source writes from the element where it can.
        let taken: ElementPart.Taken =
            if depth + 1 == place.steps.count {
                .element
            } else if let name = places.partName(of: place, after: depth + 1) {
                .named(name)
            } else {
                .unnamed
            }
        return ElementPart(taken, of: array)
    }
}

private extension IRLocal {
    /// What the local holds a place as: a local of the kind the source declares it with, or a temporary or a reference
    /// that lowering adds.
    var holder: MoveSource.Holder {
        if case .temporaryReference = self {
            .local(.refLet)
        } else {
            kind.map(MoveSource.Holder.local) ?? .temporary
        }
    }
}

private extension PlaceStep {
    /// Whether the step leads into an array's element.
    var isElement: Bool {
        switch self {
        case .field,
            .discriminant,
            .payload:
            false
        case .element,
            .elementAt:
            true
        }
    }

    /// Whether the step leads into an array's element at an index a local holds.
    var isAtIndexInLocal: Bool {
        switch self {
        case .field,
            .discriminant,
            .payload,
            .element:
            false
        case .elementAt:
            true
        }
    }
}
