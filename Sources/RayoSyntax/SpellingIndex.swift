/// The cases of an enum that its raw strings spell, grouped by the ASCII byte each spelling starts with and longest
/// first, so the lexer finds a case by comparing a few bytes in place of building and matching strings.
struct SpellingIndex<Spelled: CaseIterable & RawRepresentable & Sendable>: ~Copyable, Sendable
where Spelled.RawValue == String {
    /// For each ASCII byte, the cases whose spelling starts with it, longest first, each with its spelling's bytes.
    private let byFirstByte: [[(spelled: Spelled, spelling: [UInt8])]]

    init() {
        var groups = Array(repeating: [(spelled: Spelled, spelling: [UInt8])](), count: 128)
        for spelled in Spelled.allCases {
            let spelling = Array(spelled.rawValue.utf8)
            groups[Int(spelling[0])].append((spelled, spelling))
        }
        byFirstByte = groups.map { group in group.sorted { $0.spelling.count > $1.spelling.count } }
    }

    /// The case with the longest spelling that `bytes` hold from `start`, and that spelling's length, or nil where
    /// none does.
    func longestPrefix(
        of bytes: borrowing Span<UInt8>, from start: borrowing Int,
    ) -> (spelled: Spelled, length: Int)? {
        for candidate in candidates(startingWith: bytes[start])
        where Self.holds(bytes, candidate.spelling, at: start, upTo: bytes.count) {
            return (candidate.spelled, candidate.spelling.count)
        }
        return nil
    }

    /// The case that the bytes in `range` spell whole, or nil where none does.
    func exactMatch(of bytes: borrowing Span<UInt8>, in range: borrowing Range<Int>) -> Spelled? {
        for candidate in candidates(startingWith: bytes[range.lowerBound]) {
            let isWholeRange = candidate.spelling.count == range.count
            if isWholeRange, Self.holds(bytes, candidate.spelling, at: range.lowerBound, upTo: range.upperBound) {
                return candidate.spelled
            }
        }
        return nil
    }

    /// The cases whose spelling starts with `byte`, longest first; none where it isn't ASCII.
    private func candidates(startingWith byte: borrowing UInt8) -> [(spelled: Spelled, spelling: [UInt8])] {
        byte < 128 ? byFirstByte[Int(copy byte)] : []
    }

    /// Whether `bytes` hold `spelling` from `start`, with all of it before `end`.
    private static func holds(
        _ bytes: borrowing Span<UInt8>, _ spelling: borrowing [UInt8], at start: borrowing Int,
        upTo end: borrowing Int,
    ) -> Bool {
        guard start + spelling.count <= end else { return false }
        for index in spelling.indices where bytes[start + index] != spelling[index] { return false }
        return true
    }
}
