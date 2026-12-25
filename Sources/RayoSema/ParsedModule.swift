import RayoCheckedModule
import RayoSource
import RayoSyntax

/// The source files that share one declaration scope, in compiler input order.
public struct ParsedModule: Sendable {
    public let name: ModuleName
    public let files: [ParsedFile]
    private let indices: [SourceFileID: Int]

    /// Each file retains its original source locations for diagnostics.
    ///
    /// - Precondition: Each file must have a distinct source file ID.
    public init(_ files: consuming [ParsedFile], named name: consuming ModuleName = .main) {
        // Look up source ranges by file ID while preserving the caller's declaration order.
        indices = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($0.element.source.id, $0.offset) })
        self.name = consume name
        self.files = consume files
    }

    /// Finds the tokens for a diagnostic in this module.
    func tokenizedFile(withID id: SourceFileID) -> TokenizedFile {
        guard let index = indices[id] else {
            preconditionFailure("The source file must belong to this module")
        }

        return files[index].tokenizedFile
    }
}
