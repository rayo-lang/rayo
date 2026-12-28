import RayoCheckedModule
@testable import RayoOwnership
import Testing

struct PersistentMapTests {
    /// The locals of the given `indices`.
    private func locals(_ indices: some Sequence<Int>) -> [LocalID] {
        indices.map { LocalID(index: $0) }
    }

    /// A map that holds ten times the index of each local whose index is in `indices`.
    private func map(of indices: some Sequence<Int>) -> PersistentMap<LocalID, Int> {
        var map = PersistentMap<LocalID, Int>()
        for local in locals(indices) {
            map[local] = local.index * 10
        }
        return map
    }

    @Test func `a key given nothing is forgotten, and the others stay`() {
        var map = map(of: 0..<100)
        for local in locals(0..<100) where local.index != 42 {
            map[local] = nil
        }
        #expect(map == self.map(of: [42]))
        map[LocalID(index: 42)] = nil
        #expect(map.isEmpty)
    }

    @Test func `a change made in place starts from what the map holds, or from the value given for a new key`() {
        let original = map(of: 0..<100)
        var changed = original
        changed.change(at: LocalID(index: 5), startingFrom: -1) { $0 += 1 }
        changed.change(at: LocalID(index: 200), startingFrom: -1) { $0 += 1 }

        #expect(changed[LocalID(index: 5)] == 51 && changed[LocalID(index: 200)] == 0)
        #expect(original == map(of: 0..<100))
    }

    @Test(arguments: [
        // Few keys among many entries, and many keys among few entries.
        ([3, 50, 99], Array(0..<100), [3, 50, 99]),
        (Array(0..<100), [98, 4, 31], [4, 31, 98]),
        // Some of the keys lie before, between and after the entries.
        ([0, 2, 5, 6, 9, 12], [9, 1, 2, 7, 6], [2, 6, 9]),
        ([0, 1], [5], []), ([7], [5], []), ([], [5], []), ([5], [], []),
    ])
    func `the entries among some keys are those that the map holds, in the order of the keys`(
        keys: [Int],
        held: [Int],
        expected: [Int],
    ) {
        let entries = map(of: held).entries(among: locals(keys))
        #expect(entries.map(\.key) == locals(expected))
        #expect(entries.map(\.value) == expected.map { $0 * 10 })
    }
}
