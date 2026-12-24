import RayoCheckedModule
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
    func error(naming nonPlace: consuming NonPlaceName, _ name: consuming String) -> ErrorCode {
        expressions.error(naming: nonPlace, name)
    }

    /// A `mutable` lends its place for change, and never gives a place its value.
    var change: PlaceChange { .modify }

    /// Refuses a `let` alike whole and part by part.
    func refusal(toChangeLet name: consuming String) -> ErrorCode {
        .mutableOfLet(name: name)
    }

    /// Refuses a part of a `ref let` as an assignment into it is refused.
    func refusal(toChangeReferenceLet name: consuming String, holdsParts: consuming Bool) -> ErrorCode {
        holdsParts ? .changeOfPartOfLet(name: name) : .mutableOfReferenceLet(name: name)
    }

    /// Returns the reason a mutable borrow fails, checking immutable fields before the root.
    func refusal(toLend place: borrowing CheckedPlace) -> (ErrorCode, SourceLocation)? {
        // Walk the steps from the root, which a pointee resets, to find a `let` field.
        var type = rootType(of: place.root)
        let steps = place.steps.span
        for step in steps.indices {
            switch steps[step] {
            // A `let` field refuses the change of anything in it.
            case .field(let index, let range):
                let field = expressions.module.declarations.types.fields(of: structID(of: type))[index]
                if field.kind == .let {
                    return (.changeOfLetField(field: field.name), range)
                }
                type = field.type

            // Neither of the others is declared a `let`.
            case .payload:
                preconditionFailure("a mutable match lends its bindings through locals")
            case .element:
                // Only an array has elements to step into.
                guard case .array(_, let element) = type else {
                    preconditionFailure("an element is an array's")
                }
                type = element
            }
        }

        // The root refuses the change where a `mutable` of it would.
        return refusal(toChange: place.root, holdsParts: !steps.isEmpty).map {
            ($0, place.root.range)
        }
    }

    /// The type of the value `root` holds.
    private func rootType(of root: borrowing CheckedPlaceRoot) -> RayoType {
        switch root {
        case .local(let local, _):
            return expressions.names[local].type
        case .temporary(let value):
            return value.type
        case .pointee(let pointer, _):
            // Only a pointer has a pointee.
            guard case .pointer(let pointee) = pointer.type else {
                preconditionFailure("a pointee's pointer")
            }
            return pointee
        }
    }

    /// The struct `type` is, which a field step goes into.
    private func structID(of type: borrowing RayoType) -> StructID {
        // Only a struct has fields to step into.
        guard case .named(.structure(let id)) = copy type else {
            preconditionFailure("a field is a struct's")
        }
        return id
    }

    /// Refuses a temporary, which dies with its statement, as the address `ptr(to:)` would give of it, and as a change
    /// that would do nothing anywhere else.
    func refusal(toChange temporary: borrowing CheckedExpr) -> ErrorCode {
        // Name the temporary as the source writes it.
        let text = expressions.module.diagnosticText(at: temporary.range)
        return isLentForAddress ? .addressOfTemporary(temporary: text) : .assignToTemporary(temporary: text)
    }
}
