/// A set of indices, however far apart they are.
struct SparseIndexSet: Equatable, Sendable {
    /// The indices from 64 times `position` on, for as many as `bits` has, each in the set where its bit is.
    private struct Word: Equatable {
        let position: UInt64
        var bits: UInt64
    }

    /// The words with some index in the set, in the order of their positions.
    private var words: [Word] = []
    /// How many indices the set holds.
    private(set) var count = 0

    var isEmpty: Bool { count == 0 }

    func contains(_ index: UInt64) -> Bool {
        let place = place(ofWordAt: index / 64)
        return place < words.count && words[place].position == index / 64 && words[place].bits & Self.bit(index) != 0
    }

    mutating func insert(_ index: UInt64) {
        guard !contains(index) else {
            return
        }
        let place = place(ofWordAt: index / 64)
        if place < words.count, words[place].position == index / 64 {
            words[place].bits |= Self.bit(index)
        } else {
            words.insert(Word(position: index / 64, bits: Self.bit(index)), at: place)
        }
        count += 1
    }

    /// The indices in both this set and `other`.
    func intersection(_ other: borrowing SparseIndexSet) -> SparseIndexSet {
        var both = SparseIndexSet()
        var (place, otherPlace) = (0, 0)
        while place < words.count, otherPlace < other.words.count {
            let (word, otherWord) = (words[place], other.words[otherPlace])
            if word.position == otherWord.position, word.bits & otherWord.bits != 0 {
                both.words.append(Word(position: word.position, bits: word.bits & otherWord.bits))
                both.count += (word.bits & otherWord.bits).nonzeroBitCount
            }
            place += word.position <= otherWord.position ? 1 : 0
            otherPlace += otherWord.position <= word.position ? 1 : 0
        }
        // The set that lies in the other goes on sharing its storage.
        return both.count == count ? self : both.count == other.count ? copy other : both
    }

    /// The index in `words` of the word at `position`, or of the one that it comes before.
    private func place(ofWordAt position: UInt64) -> Int {
        var (low, high) = (0, words.count)
        while low < high {
            let middle = (low + high) / 2
            if words[middle].position < position {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// The bit of `index` in its word.
    private static func bit(_ index: UInt64) -> UInt64 {
        1 << (index % 64)
    }
}
