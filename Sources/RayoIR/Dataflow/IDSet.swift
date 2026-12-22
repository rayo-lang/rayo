import RayoCheckedModule

/// An ID that numbers the things of one kind in a function's body from zero, such as its locals.
public protocol IndexedID {
    var index: Int { get }

    init(index: Int)
}

extension LocalID: IndexedID {}
extension AccessID: IndexedID {}

/// A set of a function's locals.
public typealias LocalSet = IDSet<LocalID>
/// A set of the accesses a function's body begins.
public typealias AccessSet = IDSet<AccessID>

/// A set of the things that a function's body numbers by `ID`, for the state of a dataflow analysis, as a bit for each.
/// A set of many keeps its bits in a persistent array, so the copies a walk through a function makes share the words
/// none of them changed, and merging and comparing them cost only what differs between them.
///
/// Its code is public and inlinable, so each module compiles it for its own IDs, as `PersistentArray`'s is.
public struct IDSet<ID: IndexedID>: Equatable {
    /// The bits of a set of few IDs, indexed by ID, each set where the set holds its ID; empty in a set of many.
    @usableFromInline var fewWords: [UInt64]
    /// The bits of a set of many IDs, indexed the same way; empty in a set of few.
    @usableFromInline var manyWords: PersistentArray<UInt64>

    /// The most words a set keeps in one array, which a change copies whole: up to this many, that one copy costs less
    /// than the nodes a persistent array allocates, copies and frees for a change.
    @inlinable static var fewWordLimit: Int { 1024 }

    /// The set of none of the IDs of a function that numbers them below `count`.
    @inlinable public init(count: borrowing Int) {
        self.init(words: Array(repeating: 0, count: Self.wordCount(of: count)))
    }

    @inlinable init(words: consuming [UInt64]) {
        let isFew = words.count <= Self.fewWordLimit
        fewWords = isFew ? words : []
        manyWords = PersistentArray(isFew ? [] : words)
    }

    @inlinable public func contains(_ id: borrowing ID) -> Bool {
        word(at: Self.word(of: id)) & Self.bit(of: id) != 0
    }

    @inlinable public mutating func insert(_ id: borrowing ID) {
        let index = Self.word(of: id)
        let word = word(at: index)
        // An ID already in the set leaves it as it is, without the second walk down the array a write takes.
        guard word & Self.bit(of: id) == 0 else {
            return
        }
        setWord(word | Self.bit(of: id), at: index)
    }

    @inlinable public mutating func remove(_ id: borrowing ID) {
        let index = Self.word(of: id)
        let word = word(at: index)
        // An ID not in the set leaves it as it is, without the second walk down the array a write takes.
        guard word & Self.bit(of: id) != 0 else {
            return
        }
        setWord(word & ~Self.bit(of: id), at: index)
    }

    /// The IDs that this set or `other`, a set of the same function's IDs, holds.
    @inlinable public func union(_ other: borrowing IDSet) -> IDSet {
        var union = self
        guard !fewWords.isEmpty else {
            union.manyWords = manyWords.merged(with: other.manyWords) { $0 | $1 }
            return union
        }

        // Only a word that `other` adds to is written, so a union that adds nothing shares this set's array.
        for index in fewWords.indices where other.fewWords[index] & ~fewWords[index] != 0 {
            union.fewWords[index] |= other.fewWords[index]
        }
        return union
    }

    /// The IDs that both this set and `other`, a set of the same function's IDs, hold.
    @inlinable public func intersection(_ other: borrowing IDSet) -> IDSet {
        var both = self
        guard !fewWords.isEmpty else {
            both.manyWords = manyWords.merged(with: other.manyWords) { $0 & $1 }
            return both
        }

        // Only a word that `other` lacks bits of is written, so losing nothing shares this set's array.
        for index in fewWords.indices where fewWords[index] & ~other.fewWords[index] != 0 {
            both.fewWords[index] &= other.fewWords[index]
        }
        return both
    }

    /// The IDs that this set holds and `other`, a set of the same function's IDs, leaves out, in increasing order.
    @inlinable public func ids(notIn other: borrowing IDSet) -> [ID] {
        var ids: [ID] = []
        // Of a set of many, only the words that differ from the other set's are looked at.
        if fewWords.isEmpty {
            for index in manyWords.indices(differingFrom: other.manyWords) {
                Self.addIDs(of: word(at: index) & ~other.word(at: index), at: index, to: &ids)
            }
        } else {
            for index in fewWords.indices {
                Self.addIDs(of: word(at: index) & ~other.word(at: index), at: index, to: &ids)
            }
        }
        return ids
    }

    /// The IDs in the set, in increasing order.
    @inlinable public var ids: [ID] {
        var ids: [ID] = []
        for index in 0..<max(fewWords.count, manyWords.count) {
            Self.addIDs(of: word(at: index), at: index, to: &ids)
        }
        return ids
    }

    /// Adds to `ids`, in increasing order, those that `word`, the bits of the word at `index`, holds.
    @inlinable static func addIDs(of word: consuming UInt64, at index: borrowing Int, to ids: inout [ID]) {
        // Each bit left in the word stands for one ID, lowest first.
        while word != 0 {
            ids.append(ID(index: index * UInt64.bitWidth + word.trailingZeroBitCount))
            word &= word - 1
        }
    }

    @inlinable func word(at index: borrowing Int) -> UInt64 {
        fewWords.isEmpty ? manyWords[index] : fewWords[index]
    }

    @inlinable mutating func setWord(_ word: consuming UInt64, at index: borrowing Int) {
        if fewWords.isEmpty {
            manyWords[index] = word
        } else {
            fewWords[index] = word
        }
    }

    /// How many words hold a bit for each of `count` IDs.
    @inlinable static func wordCount(of count: borrowing Int) -> Int {
        (count + UInt64.bitWidth - 1) / UInt64.bitWidth
    }

    @inlinable static func word(of id: borrowing ID) -> Int {
        id.index / UInt64.bitWidth
    }

    @inlinable static func bit(of id: borrowing ID) -> UInt64 {
        1 << UInt64(id.index % UInt64.bitWidth)
    }
}
