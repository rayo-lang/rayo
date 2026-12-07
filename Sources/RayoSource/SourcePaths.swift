/// The path of each source file a compile reads, which a message about a position shows that position's file by.
public struct SourcePaths: Sendable {
    private let paths: [SourceFileID: String]

    /// The path of each of a compile's files, by its ID, the compiled file's among them.
    public init(_ paths: [SourceFileID: String]) {
        precondition(paths[.compiled] != nil, "a compile reads the file it compiles")
        self.paths = paths
    }

    /// The path of `file`, which must be one of the compile's files.
    public subscript(file: SourceFileID) -> String {
        guard let path = paths[file] else { preconditionFailure("file \(file.index) isn't one of the compile's") }
        return path
    }
}
