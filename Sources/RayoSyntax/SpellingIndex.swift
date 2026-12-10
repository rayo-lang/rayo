/// The cases of an enum that its raw strings spell, grouped by the ASCII byte each spelling starts with and longest
/// first, so the lexer finds a case by comparing a few bytes in place of building and matching strings.
struct SpellingIndex<Spelled: CaseIterable & RawRepresentable & Sendable>: ~Copyable, Sendable
where Spelled.RawValue == String {
    /// A case, and where its spelling's bytes sit in `spellingBytes`.
    private struct Entry: Sendable {
        let spelled: Spelled
        let start: Int
        let count: Int
    }

    /// The cases, in order of their spelling's first byte, and longest first among those that share it.
    private let entries: [Entry]

    /// Every case's spelling, one after another.
    private let spellingBytes: [UInt8]

    /// For each ASCII byte, where its cases start in `entries`, and last the number of entries, so byte `b`'s cases
    /// sit at `firstEntries[b]..<firstEntries[b + 1]`. It's an array, since each lookup copies an inline one whole.
    private let firstEntries: [Int]

    init() {
        // Check that each spelling starts with an ASCII byte, the bytes the table has a range for.
        let spellings = Spelled.allCases.map { spelled in (spelled: spelled, bytes: Array(spelled.rawValue.utf8)) }
        for (_, bytes) in spellings {
            guard let first = bytes.first, first < 128 else {
                preconditionFailure("a spelling must start with an ASCII byte")
            }
        }

        // Order the spellings so that the first one a lookup finds to match is the longest.
        let orderedSpellings = spellings.sorted { Self.isOrdered($0.bytes, before: $1.bytes) }

        // Lay the spellings end to end, and count the cases that start with each byte.
        var entries: [Entry] = []
        var spellingBytes: [UInt8] = []
        var firstEntries = [Int](repeating: 0, count: 129)
        for (spelled, bytes) in orderedSpellings {
            entries.append(Entry(spelled: spelled, start: spellingBytes.count, count: bytes.count))
            spellingBytes.append(contentsOf: bytes)
            firstEntries[Int(bytes[0]) + 1] += 1
        }

        // Each byte's cases start where those of every smaller byte end.
        for byte in 1...128 { firstEntries[byte] += firstEntries[byte - 1] }

        self.entries = entries
        self.spellingBytes = spellingBytes
        self.firstEntries = firstEntries
    }

    /// The case with the longest spelling that `bytes` hold from `start`, and that spelling's length, or nil where
    /// none does.
    func longestMatch(
        of bytes: borrowing Span<UInt8>, from start: borrowing Int,
    ) -> (spelled: Spelled, length: Int)? {
        let entries = entries.span
        for position in positions(startingWith: bytes[start]) {
            let entry = entries[position]
            if holds(entry, in: bytes, at: start, upTo: bytes.count) { return (entry.spelled, entry.count) }
        }
        return nil
    }

    /// The case that the bytes in `range` spell whole, or nil where none does.
    func exactMatch(of bytes: borrowing Span<UInt8>, in range: borrowing Range<Int>) -> Spelled? {
        let entries = entries.span
        for position in positions(startingWith: bytes[range.lowerBound]) {
            let entry = entries[position]
            let isWholeRange = entry.count == range.count
            if isWholeRange, holds(entry, in: bytes, at: range.lowerBound, upTo: range.upperBound) {
                return entry.spelled
            }
        }
        return nil
    }

    /// The positions in `entries` of the cases whose spelling starts with `byte`; none where it isn't ASCII.
    private func positions(startingWith byte: borrowing UInt8) -> Range<Int> {
        guard byte < 128 else { return 0..<0 }
        let first = Int(copy byte)
        return firstEntries[first]..<firstEntries[first + 1]
    }

    /// Whether `bytes` hold the entry's spelling from `start`, with all of it before `end`.
    private func holds(
        _ entry: borrowing Entry, in bytes: borrowing Span<UInt8>, at start: borrowing Int, upTo end: borrowing Int,
    ) -> Bool {
        guard start + entry.count <= end else { return false }
        let spelling = spellingBytes.span
        for offset in 0..<entry.count where bytes[start + offset] != spelling[entry.start + offset] { return false }
        return true
    }

    /// Whether spelling `first` comes before `second`: it starts with a smaller byte, or with the same byte and is
    /// longer. Neither spelling is empty.
    private static func isOrdered(_ first: borrowing [UInt8], before second: borrowing [UInt8]) -> Bool {
        first[0] == second[0] ? first.count > second.count : first[0] < second[0]
    }
}
