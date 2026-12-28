import RayoCheckedModule

/// An arm of a match as lowering tries it: its patterns by the code they lead to, its guard and its body.
struct MatchArm {
    /// Patterns that lead to the same code, and the names they declare there.
    struct Row {
        /// The patterns, any of which selects the row. Only an `else` has none.
        let patterns: [CheckedPattern]
        /// Declares the names that the guard reads.
        let guardNames: [CheckedStmt]
        /// Moves a consumed subject into a hidden local, where the body's names take parts out of it.
        let owner: CheckedStmt?
        /// Declares the names that the body uses.
        let bodyNames: [CheckedStmt]
    }

    let rows: [Row]
    /// The guard, which decides once a row is selected, where the arm has one.
    let condition: CheckedExpr?
    /// Whether a value that the match owns stays whole until the body ends.
    let keepsSubject: Bool
    let body: CheckedBranch

    /// The arm that `arm` checks.
    init(_ arm: borrowing CheckedArm) {
        // Tell the patterns apart only where the code after them does.
        let test = arm.test
        let namesParts = test.alternatives.contains {
            !$0.entry.isEmpty || !$0.guardNames.isEmpty
        }
        rows = if namesParts {
            test.alternatives.map {
                Row(patterns: [$0.pattern], guardNames: $0.guardNames, owner: $0.owner, bodyNames: $0.bodyNames)
            }
        } else {
            [Row(patterns: test.alternatives.map(\.pattern), guardNames: [], owner: nil, bodyNames: [])]
        }

        // Keep what the arm asks and runs then.
        condition = test.condition
        keepsSubject = test.keepsSubject
        body = arm.body
    }

    /// Whether the body's names depend on which row was selected, which the guard runs in between.
    var usesRowAfterGuard: Bool {
        condition != nil && rows.count > 1 && rows.contains { row in
            !row.bodyNames.isEmpty
        }
    }
}

extension MatchArm.Row {
    /// The tags of the values that the row takes, or nil where a value's tag alone doesn't tell.
    var tags: [Int128]? {
        var tags: [Int128] = []
        for pattern in patterns {
            guard case .enumCase(let variant, _, let payload, _) = pattern, payload.allSatisfy(\.takesAny) else {
                return nil
            }
            tags.append(Int128(variant.index))
        }
        return tags
    }
}

private extension CheckedPattern {
    /// Whether the pattern takes every value.
    var takesAny: Bool {
        if case .any = self {
            true
        } else {
            false
        }
    }
}
