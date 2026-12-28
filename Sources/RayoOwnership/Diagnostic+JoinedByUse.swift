import RayoDiagnostics
import RayoSource

extension Sequence<Diagnostic> {
    /// The errors in their order, with those that one use in the source gets on several paths joined into the first of
    /// them. Lowering may write a use out once for each path, as a match that consumes its subject moves it in each
    /// arm. A joined error has the notes of them all, in the order of the source, since each path may give another
    /// reason for it.
    func joinedByUse() -> [Diagnostic] {
        var joined: [Diagnostic] = []
        var indices: [ReportedUse: Int] = [:]
        for error in self {
            // Keep the first error of each use.
            let use = ReportedUse(code: error.code, range: error.range)
            guard let index = indices[use] else {
                indices[use] = joined.count
                joined.append(error)
                continue
            }

            // Add what any other notes that the ones before it don't.
            let known = joined[index].notes
            let added = error.notes.filter { !known.contains($0) }
            if !added.isEmpty {
                let notes = (known + added).sorted { $0.range.start < $1.range.start }
                joined[index] = Diagnostic(error.code, at: error.range, notes: notes)
            }
        }
        return joined
    }
}

/// What tells the errors of one use from those of any other: what each says, and where the source writes the use.
private struct ReportedUse: Hashable {
    let code: ErrorCode
    let range: SourceLocation?
}
