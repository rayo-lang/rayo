import RayoCheckedModule
import RayoSyntax

/// What is known of the body of each function of a check: whether it is being checked, what checking it gave, and how
/// deep it nests with the bodies that calls in it needed.
final class FunctionBodies {
    /// What a call finds of the body that gives its result type.
    enum CalledBody {
        case checked(BodyCheck)
        /// The body is being checked, and the call lies in it or in one it needs, so its result type depends on itself.
        case beingChecked
        /// The body, nested in those being checked, goes past the nesting limit.
        case tooDeep
    }

    /// How far the check of a body has come.
    private enum Progress {
        case checking
        case checked(BodyCheck)
    }

    /// What is known of one body whose check has begun.
    private struct Record {
        var progress = Progress.checking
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

    /// What checking the body of the function `id`, whose own code nests `levels` levels deep, gives. `check` checks
    /// it where nothing has yet.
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

    /// What a call in the body being checked finds of the body of the function `id`, whose own code nests `levels`
    /// levels deep. `check` checks it where nothing has yet, and its levels count inside the body being checked, since
    /// that body needs it.
    func checkForCall(
        of id: borrowing FunctionID,
        nesting levels: borrowing Int,
        by check: borrowing () -> BodyCheck,
    ) -> CalledBody {
        // A body being checked can't give its result type to a call inside it, directly or through other calls.
        if case .checking? = records[copy id]?.progress {
            return .beingChecked
        }

        // Nor can one that nests too deep.
        guard fits(id, nesting: levels) else {
            return .tooDeep
        }

        // Check any other, and count it inside the body that needs it.
        let body = self.check(of: id, nesting: levels, by: check)
        nest(id)
        return .checked(body)
    }

    /// Whether the body of the function `id`, whose own code nests `levels` levels deep, fits inside the bodies being
    /// checked without nesting past the limit. Each body counts whole, however shallow the call in it is. The bodies it
    /// needs count too once it is checked, so whichever is checked first, the same functions fit.
    private func fits(_ id: borrowing FunctionID, nesting levels: borrowing Int) -> Bool {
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

    /// Counts the body of the function `id`, checked already, inside the body being checked.
    private func nest(_ id: borrowing FunctionID) {
        guard let current, let outer = records[current], let levels = records[copy id]?.levels else {
            return
        }
        records[current]?.calledLevels = max(outer.calledLevels, levels)
    }
}
