import RayoCheckedModule

/// What is known of the body of each function of a check: whether it is being checked, what checking it gave, and
/// whether it is tainted, and so has no body in the checked program.
///
/// A body is tainted when checking it reports an error that leaves it without a meaning, such as a name that names
/// nothing, holds a statement that failed to parse, or reaches a declaration that failed, whose error was reported
/// there. An error the checker still gives a meaning, such as a value no code uses, taints nothing, so the stages
/// after checking report their errors in the body too. A tainted body may report no error of its own, so its taint is
/// recorded as it is checked.
final class FunctionBodies {
    /// How far the check of a body has come.
    private enum Progress {
        case checking
        case checked(BodyCheck)
    }

    /// What is known of one body whose check has begun.
    private struct Record {
        var progress = Progress.checking
        var isTainted = false
    }

    /// The record of each function whose body's check has begun.
    private var records: [FunctionID: Record] = [:]
    /// The function whose body is being checked, or nil outside every body. While another is checked inside it, for a
    /// call that needs the other's result type, this is the other.
    private var current: FunctionID?

    /// Whether the body being checked is tainted. Outside a body, none is.
    var isCheckingTaintedBody: Bool {
        current.map(isTainted) ?? false
    }

    /// Whether the body of the function `id` is tainted, as far as it has been checked.
    func isTainted(_ id: borrowing FunctionID) -> Bool {
        records[copy id]?.isTainted ?? false
    }

    /// Whether the check of the function `id`'s body has begun and not ended, as while a body it calls is checked.
    func isBeingChecked(_ id: borrowing FunctionID) -> Bool {
        if case .checking? = records[copy id]?.progress {
            true
        } else {
            false
        }
    }

    /// Taints the body being checked. Outside a body, a declaration that reaches a failed one fails in its own way,
    /// so this does nothing.
    func taint() {
        if let current {
            records[current]?.isTainted = true
        }
    }

    /// What checking the body of the function `id` gives, which `check` checks where nothing has yet. What `check`
    /// taints is that body.
    func check(of id: borrowing FunctionID, by check: borrowing () -> BodyCheck) -> BodyCheck {
        // A body checked already gives what it gave then.
        let id = copy id
        if case .checked(let body)? = records[id]?.progress {
            return body
        }

        // Check it as the innermost body, and go back to the one around it.
        let outer = current
        current = id
        records[id] = Record()
        let body = check()
        records[id]?.progress = .checked(body)
        current = outer
        return body
    }
}
