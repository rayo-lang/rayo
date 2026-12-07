/// Names one of the source files a compile reads, by its place among them, so a position says which file it is in.
public struct SourceFileID: Hashable, Sendable, Comparable {
    public var index: Int

    public init(index: Int) {
        self.index = index
    }

    /// The file a compile is asked to compile, which comes first.
    public static let compiled = SourceFileID(index: 0)

    public static func < (a: SourceFileID, b: SourceFileID) -> Bool {
        a.index < b.index
    }
}
