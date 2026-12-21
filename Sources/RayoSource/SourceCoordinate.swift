/// A point in a file with a one-based line and column and a zero-based byte offset.
/// Comparisons use only the line and column so callers can omit the byte offset by passing zero.
public struct SourceCoordinate: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var line: Int
    public var column: Int
    public var offset: Int

    public init(line: consuming Int, column: consuming Int, offset: consuming Int) {
        self.line = line
        self.column = column
        self.offset = offset
    }

    public static func == (a: borrowing SourceCoordinate, b: borrowing SourceCoordinate) -> Bool {
        (a.line, a.column) == (b.line, b.column)
    }

    public static func < (a: borrowing SourceCoordinate, b: borrowing SourceCoordinate) -> Bool {
        (a.line, a.column) < (b.line, b.column)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(line)
        hasher.combine(column)
    }

    public var description: String { "\(line):\(column)" }
}
