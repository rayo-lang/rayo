import RayoCheckedModule
import RayoSource
import RayoSyntax

/// The source files that share one declaration scope, in compiler input order.
public struct ParsedModule: Sendable {
    public let name: ModuleName
    public let files: [SourceFile]
    private let indices: [SourceFileID: Int]

    /// Each file retains its original source locations for diagnostics.
    ///
    /// - Precondition: Each file must have a distinct source file ID.
    public init(_ files: consuming [SourceFile], named name: consuming ModuleName = .main) {
        // Look up source ranges by file ID while preserving the caller's declaration order.
        indices = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($0.element.id, $0.offset) })
        self.name = consume name
        self.files = consume files
    }

    /// Recover the spelling from the file that contributed the expression.
    func spelling(of range: SourceRange) -> String {
        guard let index = indices[range.file] else {
            preconditionFailure("A source range must belong to this module")
        }
        return files[index].spelling(of: range)
    }
}
