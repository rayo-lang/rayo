/// A section of a source file. It includes the start coordinate and stops just before the end coordinate.
public struct SourceLocation: Sendable, Hashable, CustomStringConvertible {
    public var start: SourceCoordinate
    public var end: SourceCoordinate
    public var file: SourceFileID

    public init(
        _ start: consuming SourceCoordinate,
        _ end: consuming SourceCoordinate,
        in file: consuming SourceFileID = .compiled
    ) {
        self.start = start
        self.end = end
        self.file = file
    }

    /// Extends this location through the end of a later location in the same file.
    public func to(_ other: borrowing SourceLocation) -> SourceLocation {
        SourceLocation(start, other.end, in: file)
    }

    public var description: String { start.description }

    /// This section as a dump of the program writes it, such as `@2:9-2:10`. In a file after the first, the file's
    /// index comes before it: `@#1 2:9-2:10`.
    public var dumpText: String {
        let file = file == .compiled ? "" : "#\(file.index) "
        return "@\(file)\(start)-\(end)"
    }
}
