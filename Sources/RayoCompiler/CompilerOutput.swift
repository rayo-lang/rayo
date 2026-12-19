import RayoCheckedProgram
import RayoIR

/// How a successful stage result reaches the command line.
protocol CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError)
}

// Parsing and checking report only diagnostics.
extension CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) {}
}

extension ParsedProgram: CompilerOutput {}
extension IRProgram: CompilerOutput {}

extension CheckedProgram: CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}
