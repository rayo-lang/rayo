import RayoCheckedModule
import RayoIR
import RayoSema
import RayoSource

/// How a successful stage result reaches the command line.
protocol CompilerOutput {
    func deliver(
        to result: inout CompilerResult, paths: borrowing SourcePaths, files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError)
}

// Parsing and checking report only diagnostics.
extension CompilerOutput {
    func deliver(
        to result: inout CompilerResult, paths: borrowing SourcePaths, files: inout some FileSystem & ~Copyable,
    ) {}
}

extension ParsedModule: CompilerOutput {}
extension IRModule: CompilerOutput {}

extension CheckedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult, paths: borrowing SourcePaths, files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}
