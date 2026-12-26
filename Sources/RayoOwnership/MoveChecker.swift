import RayoCheckedModule
import RayoDiagnostics
import RayoIR

/// Checks that each move takes a value from a place the program owns and can leave empty.
enum MoveChecker {
    /// Reports invalid moves in every block, including those no path reaches.
    static func errors(in places: borrowing PlaceTypes) -> [Diagnostic] {
        var errors: [Diagnostic] = []
        for block in places.body.blocks {
            block.forEachEffect { effect in
                if let diagnostic = error(at: effect, in: places) {
                    errors.append(diagnostic)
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

    /// The error at `effect` where it moves a value out of a place that can't give it up, or nil where it doesn't.
    private static func error(at effect: consuming Effect, in places: borrowing PlaceTypes) -> Diagnostic? {
        // Only a move leaves its place without a value, and one out of a place that can give its value up is allowed. A
        // loop's next element comes out of an array that the loop owns, whose counter says which elements it has left.
        guard case .move(let place, let range) = effect else {
            return nil
        }
        guard let root = places.namingLocal(of: place) else {
            return Diagnostic(.moveFromPointee, at: range)
        }

        let source = MoveSource(holder: root.holder, liesInElement: place.steps.contains(where: \.isElement))
        guard !source.allowsMove else {
            return nil
        }

        // The error names an element by the array it lies in.
        if let innermost = place.steps.lastIndex(where: \.isElement) {
            let part = part(of: place, innermostElementAt: innermost, in: places)
            return Diagnostic(.moveFromElement(part: part), at: range)
        }

        // A place that a branch lends has no name here, since the source names it only in the branch.
        if case .temporaryReference = root {
            return Diagnostic(.moveFromLentPlace, at: range)
        }

        // Any other place that can't give its value up lies in a local of the source that doesn't own its value.
        guard let local = root.name, let kind = root.kind, let name = places.sourceName(of: place) else {
            preconditionFailure("a temporary owns its value, and a local of the source names each place inside it")
        }

        // The error names the whole local, or the part moved out of it as the source writes it.
        let part = place.steps.isEmpty ? nil : name
        return Diagnostic(code(movingOutOf: local, of: kind, part: part), at: range)
    }

    /// The error for a move out of the local `local` of `kind`, which doesn't own its value, or out of `part` of it
    /// where that is given.
    private static func code(
        movingOutOf local: consuming String,
        of kind: consuming LocalKind,
        part: consuming String?
    ) -> ErrorCode {
        switch kind {
        // A parameter that doesn't own its value can't give it up.
        case .parameter:
            part.map { .moveFieldFromParameter(field: $0, parameter: local) } ?? .moveFromParameter(name: local)
        // A reference can never give up the value it refers to.
        case .refLet,
            .refVar:
            part.map { .moveFieldFromReference(field: $0, local: local) } ?? .moveFromReference(name: local)
        case .let,
            .var,
            .ownedPart:
            preconditionFailure("a 'let' or a 'var' owns its value")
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
