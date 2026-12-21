import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

extension Compiler {
    /// Number the input files in command-line order and reserve the next ID for the prelude.
    static func sourcePaths(compiling paths: [String]) -> SourcePaths {
        let all = paths + [Std.preludePath]
        return SourcePaths(Dictionary(uniqueKeysWithValues: all.enumerated().map {
            (SourceFileID(index: $0.offset), $0.element)
        }))
    }

    static func parse(_ sources: consuming [[UInt8]], named name: ModuleName = .main) -> Compilation<ParsedModule> {
        // Assign file IDs in the same order as the paths used for diagnostics.
        var errors: [Diagnostic] = []
        var files: [ParsedFile] = []
        for (index, bytes) in sources.enumerated() {
            let source = SourceFile(id: SourceFileID(index: index), bytes: bytes)
            let (file, diagnostics) = source.parse()
            errors += diagnostics
            if let file {
                files.append(file)
            }
        }

        // Checking needs a syntax tree for every input file.
        guard files.count == sources.count else {
            return Compilation(value: nil, diagnostics: consume errors)
        }
        let module = ParsedModule(consume files, named: name)
        return Compilation(value: consume module, diagnostics: consume errors)
    }
}
