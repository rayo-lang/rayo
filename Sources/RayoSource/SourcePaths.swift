/// The path of each source file a compile reads, which a message about a position shows that position's file by.
public struct SourcePaths: Sendable {
    /// The paths, indexed by `SourceFileID`.
    private let paths: [String]

    /// The paths of a compile's files, in the order of their IDs: the compiled file's first.
    public init(_ paths: [String]) {
        precondition(!paths.isEmpty, "a compile reads the file it compiles")
        self.paths = paths
    }

    /// The path of `file`, which must be one of the compile's files.
    public subscript(file: SourceFileID) -> String {
        paths[file.index]
    }
}
