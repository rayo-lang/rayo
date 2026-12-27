/// The values a pattern accepts, with the number of alternatives at each position.
enum PatternCoverage {
    case any
    case choice(Int128, of: Int128, parts: [PatternCoverage])

    /// What is left to show before some rows are known to cover every value.
    private enum Goal {
        /// The rows cover every value.
        case covers([[PatternCoverage]])
        /// The goals after this one, up to the fallback added last, were met, so that fallback isn't needed.
        case dropsFallback
    }

    /// Whether each value is accepted by some row, which holds a pattern for each part of the value.
    static func coversAll(_ rows: borrowing [[Self]]) -> Bool {
        // A payload may have any number of values, so what is left to show is kept in arrays, not on the stack.
        var goals = [Goal.covers(copy rows)]
        /// The goals to meet in place of those since each fallback was added, once one of them fails.
        var fallbacks: [[Goal]] = []

        while let goal = goals.popLast() {
            // Goals that were met without their fallback leave it out.
            guard case .covers(let rows) = goal else {
                fallbacks.removeLast()
                continue
            }

            // Without a row, some value is left out, so only a fallback can still cover every one.
            guard let first = rows.first else {
                guard let fallback = fallbacks.popLast() else {
                    return false
                }
                goals = fallback
                continue
            }

            // A row without parts accepts what is left of the value.
            if first.isEmpty {
                continue
            }

            // Rows that accept any first part cover every value alone, or with those for each choice of that part.
            let (wildcards, choices) = split(rows)
            if let choices {
                fallbacks.append(goals + choices.map(Goal.covers))
                goals.append(.dropsFallback)
            }
            goals.append(.covers(wildcards))
        }
        return true
    }

    /// Splits `rows` by their first parts: the rest of each row that accepts any first part, and, where the others
    /// name every choice of that part, the rows that remain for each choice.
    private static func split(_ rows: borrowing [[Self]]) -> (wildcards: [[Self]], choices: [[[Self]]]?) {
        // Put each row with the choice it names, whose own parts come before the rest of the row.
        var wildcards: [[Self]] = []
        var groups: [Int128: (partCount: Int, rows: [[Self]])] = [:]
        var choiceCount: Int128 = 0
        for row in copy rows {
            let rest = Array(row.dropFirst())
            switch row[0] {
            case .any:
                wildcards.append(rest)
            case .choice(let key, let total, let parts):
                choiceCount = total
                groups[key, default: (parts.count, [])].rows.append(parts + rest)
            }
        }

        // A choice that no row names is left to the rows that accept any.
        guard !groups.isEmpty, groups.count == choiceCount else {
            return (wildcards, nil)
        }

        // Those rows accept every choice too, whatever its parts.
        let choices = groups.values.map { group in
            let anyParts = Array(repeating: Self.any, count: group.partCount)
            return group.rows + wildcards.map { anyParts + $0 }
        }
        return (wildcards, choices)
    }
}
