/// A set of the things that a function's body numbers by `ID`, which can note each one it gains or loses. So a walk that
/// follows the set through a block looks at what changes alone, and not through the whole set at each point.
struct NotedIDSet<ID: IndexedID>: Equatable {
    /// What the set holds.
    private(set) var ids: IDSet<ID>
    /// Each ID that the set gained or lost since it began to note them, in turn; nil in a set that notes none.
    private var notes: [ID]?

    /// The set of none of the IDs of a function that numbers them below `count`, which notes no changes.
    init(count: borrowing Int) {
        self.init(IDSet(count: count))
    }

    private init(_ ids: consuming IDSet<ID>) {
        self.ids = ids
        notes = nil
    }

    mutating func insert(_ id: borrowing ID) {
        guard !ids.contains(id) else {
            return
        }
        ids.insert(id)
        notes?.append(copy id)
    }

    mutating func remove(_ id: borrowing ID) {
        guard ids.contains(id) else {
            return
        }
        ids.remove(id)
        notes?.append(copy id)
    }

    /// The IDs that this set or `other`, a set of the same function's IDs, holds, as a set that notes no changes.
    func union(_ other: borrowing Self) -> Self {
        Self(ids.union(other.ids))
    }

    /// Notes each change from here on.
    mutating func noteChanges() {
        notes = []
    }

    /// The IDs, in increasing order, that the set holds now and didn't after its first `seen` changes, or the other way
    /// round. Counts the changes since then into `seen`.
    func changes(after seen: inout Int) -> [ID] {
        // Most points change one ID at most.
        let new = (notes ?? [])[seen...]
        seen += new.count
        guard new.count > 1 else {
            return Array(new)
        }

        // An ID that changed twice is back as it was.
        var changed: [Int: ID] = [:]
        for id in new where changed.removeValue(forKey: id.index) == nil {
            changed[id.index] = id
        }
        return changed.values.sorted { $0.index < $1.index }
    }

    /// Whether two sets hold the same, whatever each noted.
    static func == (first: borrowing Self, second: borrowing Self) -> Bool {
        first.ids == second.ids
    }
}
