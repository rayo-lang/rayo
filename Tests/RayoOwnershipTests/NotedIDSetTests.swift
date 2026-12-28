import RayoCheckedModule
@testable import RayoOwnership
import Testing

/// The local of each of `indices`.
private func locals(_ indices: Int...) -> [LocalID] {
    indices.map { LocalID(index: $0) }
}

struct NotedIDSetTests {
    /// A set of `count` locals that notes its changes from where it holds the locals 1 and 2.
    private func notingSet(count: Int) -> NotedIDSet<LocalID> {
        var set = NotedIDSet<LocalID>(count: count)
        for local in locals(1, 2) {
            set.insert(local)
        }
        set.noteChanges()
        return set
    }

    @Test(arguments: [200, 70_000])
    func `the changes since the last look are the IDs that the set gained or lost`(count: Int) {
        var set = notingSet(count: count)
        var seen = 0
        #expect(set.changes(after: &seen) == [])

        // Two of these change nothing.
        set.insert(LocalID(index: 199))
        set.insert(LocalID(index: 1))
        set.remove(LocalID(index: 2))
        set.remove(LocalID(index: 3))
        #expect(set.changes(after: &seen) == locals(2, 199))
        #expect(set.changes(after: &seen) == [])

        set.remove(LocalID(index: 1))
        #expect(set.changes(after: &seen) == locals(1))
        #expect(set.ids.ids == locals(199))
    }

    @Test func `an ID that is back as it was at the last look isn't among the changes`() {
        var set = notingSet(count: 200)
        var seen = 0
        for local in locals(1, 5) {
            set.remove(local)
            set.insert(local)
        }
        #expect(set.changes(after: &seen) == locals(5))
        set.remove(LocalID(index: 5))
        set.insert(LocalID(index: 5))
        #expect(set.changes(after: &seen) == [])
    }

    @Test func `what a set noted bears on neither whether it equals another nor its union`() {
        var changed = notingSet(count: 200)
        changed.remove(LocalID(index: 1))
        let union = changed.union(notingSet(count: 200))
        changed.insert(LocalID(index: 1))

        #expect(changed == notingSet(count: 200))
        #expect(union == notingSet(count: 200))
    }
}
