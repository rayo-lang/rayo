/// The values a pattern accepts, with the number of alternatives at each position.
enum PatternCoverage {
    case any
    case choice(Int128, of: Int128, parts: [PatternCoverage])

    /// Specialize the first constrained column for each choice. An unmentioned choice can only match a wildcard.
    static func coversAll(_ rows: borrowing [[Self]]) -> Bool {
        guard let first = rows.first else { return false }
        guard !first.isEmpty else { return true }
        var defaults: [[Self]] = []
        var groups: [Int128: [[Self]]] = [:]
        var count: Int128 = 0
        for row in copy rows {
            let rest = Array(row.dropFirst())
            switch row[0] {
            case .any: defaults.append(rest)
            case .choice(let key, let total, let parts):
                count = total
                groups[key, default: []].append(parts + rest)
            }
        }
        if coversAll(defaults) { return true }
        guard !groups.isEmpty, groups.count == count else { return false }
        for group in groups.values {
            guard let sample = group.first else { return false }
            let wildcards = Array(repeating: Self.any, count: sample.count - first.count + 1)
            if !coversAll(group + defaults.map { wildcards + $0 }) { return false }
        }
        return true
    }
}
