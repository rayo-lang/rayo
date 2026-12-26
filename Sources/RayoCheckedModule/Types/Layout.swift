/// How a value lies in memory: the bytes it takes, and the alignment its address is a multiple of. The size is a
/// multiple of the alignment, so values of the type lie one after another in an array.
public struct Layout: Hashable, Sendable {
    public var size: Int
    public var alignment: Int

    public init(size: Int, alignment: Int) {
        self.size = size
        self.alignment = alignment
    }

    /// The layout of an array of `count` values laid out as this one, or nil where its size doesn't fit in an Int.
    /// The values lie end to end, each at its index times this size, which is a multiple of the alignment, so each
    /// value is aligned. Values that take no memory fit whatever their count.
    func array(of count: borrowing UInt64) -> Layout? {
        let (bytes, overflowed) = count.multipliedReportingOverflow(by: UInt64(size))
        guard !overflowed, let size = Int(exactly: bytes) else {
            return nil
        }
        return Layout(size: size, alignment: alignment)
    }

    /// The first multiple of `alignment` at or after `offset`, or nil where an Int can't hold it.
    static func aligned(_ offset: borrowing Int, to alignment: borrowing Int) -> Int? {
        // Add what the offset lacks to the next multiple of the alignment.
        let remainder = offset % alignment
        let padding = remainder == 0 ? 0 : alignment - remainder
        let (result, overflow) = offset.addingReportingOverflow(padding)
        return overflow ? nil : result
    }
}
