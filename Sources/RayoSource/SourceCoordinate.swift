/// A point in a file, with a one-based line and column and a zero-based byte offset. The offset finds the file's text
/// there, so it must be the point's own. Points inside one character share a line and a column.
public struct SourceCoordinate: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var line: Int
    public var column: Int
    public var offset: Int

    public init(line: consuming Int, column: consuming Int, offset: consuming Int) {
        self.line = line
        self.column = column
        self.offset = offset
    }

    public static func < (a: borrowing SourceCoordinate, b: borrowing SourceCoordinate) -> Bool {
        (a.line, a.column, a.offset) < (b.line, b.column, b.offset)
    }

    public var description: String { "\(line):\(column)" }
}
