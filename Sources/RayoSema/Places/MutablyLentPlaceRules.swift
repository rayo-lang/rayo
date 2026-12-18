import RayoCheckedProgram
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The rules for the place that `mutable` lends for change, which must be changeable, as an assignment's target must.
/// A `let` is never lent so, even whole, though an assignment may give it its value.
struct MutablyLentPlaceRules {
    let expressions: ExpressionChecker
    /// Whether the place is lent to `ptr(to:)`, which gives its address.
    let isLentForAddress: Bool
}

extension MutablyLentPlaceRules: ChangeablePlaceRules {
    func error(naming nonPlace: NonPlaceName, _ name: String) -> ErrorCode {
        expressions.error(naming: nonPlace, name)
    }

    /// A `mutable` lends its place for change, and never gives a place its value.
    var change: PlaceChange { .modify }

    /// Refuses a `let` alike whole and part by part.
    func refusal(toChangeLet name: String) -> ErrorCode {
        .mutableOfLet(name: name)
    }

    /// Refuses a part of a `ref let` as an assignment into it is refused.
    func refusal(toChangeReferenceLet name: String, holdsParts: Bool) -> ErrorCode {
        holdsParts ? .changeOfPartOfLet(name: name) : .mutableOfReferenceLet(name: name)
    }

    /// Returns the reason a mutable borrow fails, checking immutable fields before the root.
    func refusal(toLend place: borrowing CheckedPlace) -> (ErrorCode, SourceRange)? {
        // Walk the steps from the root, which a pointee resets, to find a `let` field.
        var type = rootType(of: place.root)
        let steps = place.steps.span
        for step in steps.indices {
            switch steps[step] {
            case .field(let index, let range):
                let field = expressions.file.declarations.types.fields(of: structID(of: type))[index]
                if field.kind == .let { return (.changeOfLetField(field: field.name), range) }
                type = field.type
            case .payload, .discriminant:
                preconditionFailure("a mutable match lends its bindings through locals")
            case .element:
                guard case .array(_, let element) = type else { preconditionFailure("an element is an array's") }
                type = element
            }
        }

        // The root refuses the change where a `mutable` of it would.
        return refusal(toChange: place.root, holdsParts: !steps.isEmpty).map {
            ($0, place.root.range)
        }
    }

    /// The type of the value `root` holds.
    private func rootType(of root: CheckedPlaceRoot) -> RayoType {
        switch root {
        case .local(let local, _): expressions.names[local].type
        case .temporary(let value): value.type
        case .pointee(let pointer, _):
            if case .pointer(let pointee) = pointer.type { pointee } else { preconditionFailure("a pointee's pointer") }
        }
    }

    /// The struct `type` is, which a field step goes into.
    private func structID(of type: RayoType) -> StructID {
        guard case .named(.structure(let id)) = type else { preconditionFailure("a field is a struct's") }
        return id
    }

    /// Refuses a temporary, which dies with its statement, as the address `ptr(to:)` would give of it, and as a change
    /// that would do nothing anywhere else.
    func refusal(toChange temporary: CheckedExpr) -> ErrorCode {
        let spelling = expressions.file.spelling(of: temporary.range)
        return isLentForAddress ? .addressOfTemporary(temporary: spelling) : .assignToTemporary(temporary: spelling)
    }
}
