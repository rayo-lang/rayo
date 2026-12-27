import RayoCheckedModule
import RayoSyntax

/// What is known of the body of each function of a check: whether it is being checked, what checking it gave, how deep
/// it nests with the bodies that calls in it needed, and whether it is tainted, and so has no body in the checked
/// program.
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
        /// How many levels deep the body's code nests, the body itself included.
        let ownLevels: Int
        /// The most levels of any body checked for this one, to give a call in it its result type.
        var calledLevels = 0

        /// How many levels deep checking the body nests, with the bodies it needs inside it.
        var levels: Int {
            ownLevels + calledLevels
        }
    }

    /// The record of each function whose body's check has begun.
    private var records: [FunctionID: Record] = [:]
    /// The function whose body is being checked, or nil outside every body. While another is checked inside it, for a
    /// call that needs the other's result type, this is the other.
    private var current: FunctionID?
    /// How many levels deep the code of the bodies being checked nests, each inside the one whose call needs it.
    private var openLevels = 0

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

    /// Whether the body of the function `id`, whose own code nests `levels` levels deep, fits inside the bodies being
    /// checked without nesting past the limit. Each body counts whole, however shallow the call in it is. The bodies it
    /// needs count too once it is checked, so whichever is checked first, the same functions fit.
    func fits(_ id: borrowing FunctionID, nesting levels: borrowing Int) -> Bool {
        // A body that gave no result was reported, and a call of its function fails without checking it again.
        let record = records[copy id]
        if case .checked(let body)? = record?.progress, body.result == nil {
            return true
        }

        // Any other body nests with what it needs, as far as that is known.
        let needed = if let record {
            record.levels
        } else {
            copy levels
        }
        return openLevels + needed <= NestingKind.expression.maximumDepth
    }

    /// What checking the body of the function `id`, whose own code nests `levels` levels deep, gives. `check` checks
    /// it where nothing has yet, and what it taints is that body.
    func check(
        of id: borrowing FunctionID,
        nesting levels: borrowing Int,
        by check: borrowing () -> BodyCheck,
    ) -> BodyCheck {
        // A body checked already gives what it gave then.
        let id = copy id
        if case .checked(let body)? = records[id]?.progress {
            return body
        }

        // Check it as the innermost body, and go back to the one around it.
        let outer = current
        current = id
        records[id] = Record(ownLevels: copy levels)
        openLevels += levels
        let body = check()
        records[id]?.progress = .checked(body)
        openLevels -= levels
        current = outer
        return body
    }

    /// Counts the body of the function `id`, checked already, inside the body being checked, which needs it.
    func nest(_ id: borrowing FunctionID) {
        guard let current, let outer = records[current], let levels = records[copy id]?.levels else {
            return
        }
        records[current]?.calledLevels = max(outer.calledLevels, levels)
    }
}
