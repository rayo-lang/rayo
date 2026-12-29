import RayoCheckedModule
@testable import RayoOwnership
import Testing

/// The largest of a map's values.
private struct Largest: MapSummary {
    let value: Int

    init(of value: borrowing Int) {
        self.value = copy value
    }

    func joined(with other: borrowing Largest) -> Largest {
        value < other.value ? copy other : self
    }
}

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

    @Test func `a map counts its keys, whatever put them there or took them away`() {
        // Put keys, one of them twice, and take one away.
        var map = map(of: 0..<100)
        map[LocalID(index: 7)] = 1
        map[LocalID(index: 8)] = nil
        #expect(map.count == 99)

        // Count what a merge joins, and what a change to a copy leaves.
        let merged = map.merged(with: self.map(of: 50..<150)) { max($0, $1) }
        #expect(merged.count == 149)
        map.removeAll(after: { $0.index < 10 }, while: { $0.index < 60 })
        #expect(map.count == 49 && merged.count == 149)
        #expect(PersistentMap<LocalID, Int>().count == 0)
    }

    @Test func `a key whose rule gives nothing is left out of a merge`() {
        let even = map(of: stride(from: 0, to: 100, by: 2))
        let merged = even.merged(
            with: map(of: stride(from: 0, to: 100, by: 3)),
            both: { max($0, $1) },
            onlyInFirst: { local, value in local.index < 50 ? value : nil },
            onlyInSecond: { _, _ in nil },
        )
        let expected = (0..<100).map { index in
            index % 6 == 0 || index % 2 == 0 && index < 50 ? index * 10 : nil
        }
        #expect(locals(0..<100).map { merged[$0] } == expected)
        #expect(merged.count == expected.count { $0 != nil })
    }

    @Test func `a map keeps the summary of its values through every change`() {
        // Add the values, and change the largest.
        var map = SummarizedMap<LocalID, Int, Largest>()
        #expect(map.summary == nil)
        for local in locals(0..<100) {
            map.put(local.index, at: local)
        }
        let first = map
        map.change(at: LocalID(index: 99), startingFrom: 0) { $0 = 5 }
        #expect(map.summary?.value == 98 && first.summary?.value == 99)
        map.put(1, at: LocalID(index: 98))
        #expect(map.summary?.value == 97)

        // Merge copies, and take the largest values out.
        #expect(map.merged(with: first) { max($0, $1) }.summary?.value == 99)
        map[LocalID(index: 97)] = nil
        #expect(map.summary?.value == 96)
        map.removeAll(after: { $0.index < 50 }, while: { _ in true })
        #expect(map.summary?.value == 49)
    }

    @Test func `a value that is replaced changes the summary as its caller says`() {
        var map = SummarizedMap<LocalID, Int, Largest>()
        for local in locals(0..<100) {
            map.put(local.index, at: local)
        }
        let first = map

        // A larger value may only raise what it is part of. The path to a key is a few dozen keys long.
        var updated = 0
        for value in [40, 200] {
            map.replace(at: LocalID(index: 7), with: value) { old, changed, rest in
                updated += 1
                #expect(rest.reduce(changed.from) { $0.joined(with: $1) }.value == old.value)
                return old.joined(with: changed.to)
            }
        }
        #expect(map.summary?.value == 200 && map[LocalID(index: 7)] == 200 && map.count == 100)
        #expect(first.summary?.value == 99 && first[LocalID(index: 7)] == 7)
        #expect(updated < 100)
    }

    @Test func `the common keys of two maps are those that both hold and that the rule keeps`() {
        let even = map(of: stride(from: 0, to: 100, by: 2))
        let common = even.common(with: map(of: stride(from: 0, to: 100, by: 3))) { first, _ in first }
        #expect(common.keys == locals(0..<100).filter { $0.index % 6 == 0 })

        // The rule sees only the keys whose values differ.
        var changed = even
        changed[LocalID(index: 4)] = 1
        changed[LocalID(index: 6)] = 2
        let kept = even.common(with: changed) { first, second in second == 1 ? nil : first + second }
        #expect(kept[LocalID(index: 4)] == nil && kept[LocalID(index: 6)] == 62)
        #expect(kept.count == even.count - 1)
    }

    @Test func `a map without the keys of another keeps the rest, and what the rule gives where the two differ`() {
        let all = map(of: 0..<100)
        let odd = all.subtracting(map(of: stride(from: 0, to: 100, by: 2))) { _, _ in nil }
        #expect(odd.keys == locals(0..<100).filter { $0.index % 2 == 1 })
        #expect(all.subtracting(all) { _, _ in nil }.isEmpty)
        #expect(all.subtracting(PersistentMap()) { _, _ in nil } == all)

        var changed = all
        changed[LocalID(index: 4)] = 1
        let rest = all.subtracting(changed) { first, second in first == second ? nil : first - second }
        #expect(rest.keys == locals([4]) && rest[LocalID(index: 4)] == 39)
    }

    @Test func `a search picks a key by itself and by what the map holds for it`() {
        let map = map(of: 0..<100)
        #expect(map.contains { local, value in local.index == 42 && value == 420 })
        #expect(!map.contains { _, value in value == 1000 })
    }
}
