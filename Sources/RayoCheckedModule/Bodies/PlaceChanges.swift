internal import Synchronization

/// Whether evaluating an expression may change a place that code around it reads, as far as its own code says.
enum PlaceChanges: Sendable {
    /// It changes none, whatever it calls.
    case never
    /// Only a call in it may change one, through a pointer. The answer is kept once it is worked out.
    case throughCalls(CallChanges)
    /// It runs statements, lends a place for change or moves a value out of one.
    case always

    /// Whether the expression may change a place where each function that it calls may.
    var isPossible: Bool {
        switch self {
        case .never:
            false
        case .throughCalls,
            .always:
            true
        }
    }

    /// Whether the expression may change a place whatever the functions that it calls do.
    var isCertain: Bool {
        switch self {
        case .always:
            true
        case .never,
            .throughCalls:
            false
        }
    }
}

/// Whether the functions that one expression calls may change a place, which every copy of the expression shares.
/// Lowering asks it of an expression and then of each part inside, so an answer that each ask worked out again would
/// take time that grows with the square of how deep calls nest.
final class CallChanges: Sendable {
    /// The answer, or nil until the first ask.
    private let known = Mutex<Bool?>(nil)

    /// The answer, which `workOut` gives on the first ask. The functions of the one program that holds the expression
    /// decide it, so every ask would come to the same one.
    func settled(by workOut: () -> Bool) -> Bool {
        // An expression asked before already keeps its answer.
        if let answer = known.withLock({ $0 }) {
            return answer
        }

        // Keep the answer for the next ask.
        let answer = workOut()
        known.withLock { $0 = answer }
        return answer
    }
}

extension CheckedExprKind {
    /// Whether an expression of this kind may change a place, worked out from its parts' own answers.
    var placeChanges: PlaceChanges {
        if mayChangePlaces(whereParts: \.placeChanges.isCertain, orCalls: { _ in false }) {
            .always
        } else if mayChangePlaces(whereParts: \.placeChanges.isPossible, orCalls: \.mayChangePointees) {
            .throughCalls(CallChanges())
        } else {
            .never
        }
    }

    /// Whether evaluating an expression of this kind may change a place that code around it reads, where `parts` says
    /// whether evaluating each expression inside it may, and `calls` whether a call of each callee may through a
    /// pointer. Any statement may assign, so a block or a branch that runs one may change places, and so may a match,
    /// whose arms declare names as statements do.
    func mayChangePlaces(
        whereParts parts: (CheckedExpr) -> Bool,
        orCalls calls: (Callee) -> Bool,
    ) -> Bool {
        switch self {
        case .integerLiteral, .floatLiteral, .boolLiteral:
            false
        case .place(let place, let use):
            use == .move || use == .lendForChange || place.mayChangePlaces(whereParts: parts)
        case .copy(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            place.mayChangePlaces(whereParts: parts)
        case .consume:
            true
        case .unary(_, let operand),
            .filledArray(let operand):
            parts(operand)
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            parts(left) || parts(right)
        case .call(let callee, let arguments):
            calls(callee) || arguments.contains { $0.mayChangePlaces(whereParts: parts) }
        case .if(let condition, let then, let otherwise):
            parts(condition) || then.mayChangePlaces(whereParts: parts) || otherwise.mayChangePlaces(whereParts: parts)
        case .match:
            true
        case .block(let statements, let value):
            !statements.isEmpty || value.map(parts) == true
        case .arrayLiteral(let elements):
            elements.contains(where: parts)
        }
    }
}

extension CheckedArgument {
    /// Whether passing the argument may change a place: a place lent for change does, and a value may where `parts`
    /// says so of it.
    func mayChangePlaces(whereParts parts: (CheckedExpr) -> Bool) -> Bool {
        switch self {
        case .mutable:
            true
        case .borrowed(let value),
            .owned(let value):
            parts(value)
        }
    }
}

private extension CheckedBranch {
    /// Whether running the branch may change a place: it runs a statement, or `parts` says that its value may.
    func mayChangePlaces(whereParts parts: (CheckedExpr) -> Bool) -> Bool {
        !statements.isEmpty || value.map(parts) == true
    }
}

private extension CheckedPlace {
    /// Whether naming the place may change a place: `parts` says so of its root's value, the pointer it lies at, or an
    /// index in it.
    func mayChangePlaces(whereParts parts: (CheckedExpr) -> Bool) -> Bool {
        // Ask the value that the place starts from, where it starts from one.
        let rootChangesPlaces = switch root {
        case .temporary(let value),
            .pointee(let value, _):
            parts(value)
        case .local:
            false
        }

        // Ask the index of each element on the way.
        return rootChangesPlaces || steps.contains { step in
            guard case .element(let index, _, _) = step else {
                return false
            }
            return parts(index)
        }
    }
}

private extension Callee {
    /// Whether the call may change a place through a pointer, as far as the callee alone says. What a function does
    /// depends on its body, so any function may.
    var mayChangePointees: Bool {
        switch self {
        case .builtin(let builtin):
            builtin.pointers.mayChangePointees
        case .function:
            true
        }
    }
}
