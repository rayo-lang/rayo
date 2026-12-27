@testable import RayoOwnership
import Testing

struct PersistentArrayTests {
    @Test func `an array holds the elements it is made of, and a change to a copy leaves the original as it was`() {
        let original = PersistentArray(Array(0..<1000))
        var copy = original
        copy[700] = -1

        #expect((0..<1000).map { original[$0] } == Array(0..<1000))
        #expect(copy[700] == -1)
        #expect(copy[699] == 699 && copy[701] == 701)
    }

    @Test func `arrays are equal where every element is, however each came to hold it`() {
        let original = PersistentArray(Array(0..<1000))
        var changed = original
        changed[3] = -1
        var changedBack = changed
        changedBack[3] = 3

        #expect(changed != original)
        #expect(changedBack == original)
        #expect(PersistentArray(Array(0..<1000)) == original)
        #expect(PersistentArray(Array(0..<999)) != original)
    }

    @Test func `writing the element an array already holds leaves it as it was`() {
        let original = PersistentArray(Array(0..<1000))
        var rewritten = original
        rewritten[500] = 500

        #expect(rewritten == original)
        #expect((0..<1000).map { rewritten[$0] } == Array(0..<1000))
    }

    @Test func `a change to an element in place builds on the last one, and leaves an earlier copy as it was`() {
        var changed = PersistentArray(Array(repeating: [0], count: 1000))
        changed.change(at: 700) { $0.append(1) }
        let copy = changed
        changed.change(at: 700) { $0.append(2) }
        changed.change(at: 701) { $0.append(3) }

        #expect(changed[700] == [0, 1, 2] && changed[701] == [0, 3])
        #expect(copy[700] == [0, 1] && copy[701] == [0])
        #expect(changed.indices(differingFrom: copy) == [700, 701])
    }

    @Test(arguments: [0, 1, 7, 8, 9, 63, 65, 511, 513, 4095, 4097, 40_000])
    func `an array of any count holds the elements it is made of, whatever part of a node it fills`(count: Int) {
        var array = PersistentArray(Array(0..<count))
        let copy = array
        for index in 0..<count {
            array[index] = -index
        }

        #expect((0..<count).map { array[$0] } == (0..<count).map { -$0 })
        #expect((0..<count).map { copy[$0] } == Array(0..<count))
        #expect((array == copy) == (count <= 1))
    }

    @Test func `a merge that matches one array for a while, then neither, keeps every combined element`() {
        // The leaf from 40 matches the second array at 40, then neither at 41. The 64-wide branch over the first 64
        // matches the first array at its first leaf, then neither; the 512-wide branch from 1024 matches the second.
        var first = PersistentArray(Array(repeating: 0, count: 2000))
        var second = first
        first[3] = 5
        second[40] = 7
        first[41] = 9
        second[1500] = 2

        let merged = first.merged(with: second, combining: max)
        let expected = (0..<2000).map { [3: 5, 40: 7, 41: 9, 1500: 2][$0] ?? 0 }
        #expect((0..<2000).map { merged[$0] } == expected)
        #expect(merged != first && merged != second)
    }

    @Test func `two arrays differ at the indices whose elements differ, in order, whatever parts they share`() {
        // The leaf from 40 is written and written back, so it holds the original's elements in a node of its own.
        let original = PersistentArray(Array(repeating: 0, count: 2000))
        var changed = original
        changed[1500] = 1
        changed[3] = 2
        changed[40] = 3
        changed[40] = 0
        changed[41] = 4

        #expect(changed.indices(differingFrom: original) == [3, 41, 1500])
        #expect(original.indices(differingFrom: changed) == [3, 41, 1500])
        #expect(changed.indices(differingFrom: changed).isEmpty)
        #expect(PersistentArray(Array(repeating: 0, count: 2000)).indices(differingFrom: original).isEmpty)
    }

    @Test func `a merge combines the elements at each index`() {
        let first = PersistentArray(Array(0..<100))
        let second = PersistentArray(Array(100..<200))

        let merged = first.merged(with: second, combining: +)
        #expect((0..<100).map { merged[$0] } == (0..<100).map { 2 * $0 + 100 })
    }
}
