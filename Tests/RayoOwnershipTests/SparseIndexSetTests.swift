@testable import RayoOwnership
import Testing

struct SparseIndexSetTests {
    /// The set of `indices`, inserted in the order they come in.
    private func set(of indices: some Sequence<UInt64>) -> SparseIndexSet {
        var set = SparseIndexSet()
        for index in indices {
            set.insert(index)
        }
        return set
    }

    @Test func `a set holds the indices inserted, however far apart, and counts each once`() {
        let indices: [UInt64] = [.max, 0, 64, 63, 1 << 40, 64, 0]
        let set = set(of: indices)

        #expect(set.count == 5 && !set.isEmpty)
        #expect(indices.allSatisfy(set.contains))
        #expect(![1, 62, 65, 1 << 41, .max - 1].contains(where: set.contains))
        #expect(SparseIndexSet().isEmpty && !SparseIndexSet().contains(0))
    }

    @Test func `sets are equal where they hold the same, whatever the order it came in`() {
        #expect(set(of: (0..<500).map { $0 * 7 }) == set(of: (0..<500).reversed().map { $0 * 7 }))
        #expect(set(of: [1, 2]) != set(of: [1, 3]))
    }

    @Test func `an intersection holds what both sets do`() {
        let both = set(of: stride(from: 0, to: 1000, by: 2)).intersection(set(of: stride(from: 0, to: 1000, by: 3)))
        #expect(both == set(of: stride(from: 0, to: 1000, by: 6)))
        #expect(both.count == 167)

        // A set that lies in the other stays as it is, and sets apart have nothing in common.
        #expect(both.intersection(set(of: 0..<1000)) == both && set(of: 0..<1000).intersection(both) == both)
        #expect(set(of: [1, 200]).intersection(set(of: [2, 300])).isEmpty)
    }
}
