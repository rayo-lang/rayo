/// The accesses that some path to a point of a function has not begun, which nothing there may use or end.
public struct UnbegunAccessState: DataflowState {
    /// Whether some path hasn't begun each access, indexed by `AccessID`. Blocks begin few accesses, so their states
    /// share the rest.
    private var isUnbegun: PersistentArray<Bool>

    public var direction: DataflowDirection { .forward }

    /// The state on entry to a function that numbers its accesses below `accessCount`, none of which any path has
    /// begun yet.
    public init(accessCount: borrowing Int) {
        isUnbegun = PersistentArray(Array(repeating: true, count: accessCount))
    }

    public func merged(with other: borrowing UnbegunAccessState) -> UnbegunAccessState {
        var merged = self
        merged.isUnbegun = isUnbegun.merged(with: other.isUnbegun) { $0 || $1 }
        return merged
    }

    /// Whether some path to the point hasn't begun `access`.
    public func contains(_ access: borrowing AccessID) -> Bool {
        isUnbegun[access.index]
    }

    public mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        guard case .begin(let id, _) = effect else {
            return
        }
        isUnbegun[id.index] = false
    }
}
