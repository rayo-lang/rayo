/// A section of a source file. It includes the start coordinate and stops just before the end coordinate.
public struct SourceLocation: Sendable, Hashable, CustomStringConvertible {
    public var start: SourceCoordinate
    public var end: SourceCoordinate
    public var file: SourceFileID

    public init(_ start: SourceCoordinate, _ end: SourceCoordinate, in file: SourceFileID = .compiled) {
        self.start = start
        self.end = end
        self.file = file
    }

    /// Extends this location through the end of a later location in the same file.
    public func to(_ other: SourceLocation) -> SourceLocation {
        SourceLocation(start, other.end, in: file)
    }

    public var description: String { start.description }
}
