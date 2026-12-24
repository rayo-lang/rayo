public import RayoSource

/// The top-level syntax tree and the tokenized file it was parsed from.
public struct ParsedFile: Sendable {
    public let tokenizedFile: TokenizedFile
    public let items: [FileItem]

    /// The input that all locations in this tree refer to.
    public var source: SourceFile {
        borrow { tokenizedFile.source }
    }
}

/// A top-level declaration or a `static if` that groups top-level items.
public enum FileItem: Sendable {
    case declaration(Declaration)
    case staticIf(StaticIf<[FileItem]>)
    /// A `static if` that failed to parse, with the items of all its branches that the parser read before the error.
    case failedStaticIf([FileItem])
}
