import RayoSource

/// The operations in a body that only `unsafe` code may run, each with the `unsafe` it lies in. A place that needs
/// `unsafe` is told by them from one that `unsafe` only surrounds.
final class UnsafeOperations {
    /// Where each operation is written, and the innermost `unsafe` around it, or nil where it lies in none.
    private var operations: [(range: SourceLocation, enclosingUnsafe: SourceLocation?)] = []

    /// Notes an operation written at `range`, where `enclosingUnsafe` is the innermost `unsafe` around it.
    func note(at range: consuming SourceLocation, in enclosingUnsafe: consuming SourceLocation?) {
        operations.append((range, enclosingUnsafe))
    }

    /// Whether code written at `range` needs an `unsafe` around it once every `unsafe` around the part of it at `part`
    /// is left out. An operation that has an `unsafe` of its own beside the part, as an index may, needs no other.
    func needsUnsafe(at range: borrowing SourceLocation, withoutThoseAround part: borrowing SourceLocation) -> Bool {
        operations.contains { [range = copy range, part = copy part] operation in
            range.contains(operation.range) && operation.enclosingUnsafe.map { $0.contains(part) } ?? true
        }
    }
}

private extension SourceLocation {
    /// Whether `other` lies in this section, or is all of it.
    func contains(_ other: consuming SourceLocation) -> Bool {
        file == other.file && start <= other.start && other.end <= end
    }
}
