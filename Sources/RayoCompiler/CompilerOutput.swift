import RayoCheckedProgram
import RayoIR

/// How a successful stage result reaches the command line.
protocol CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) throws(CompilationError)
}

// Parsing and checking report only diagnostics.
extension CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) {}
}

extension ParsedProgram: CompilerOutput {}
extension IRProgram: CompilerOutput {}

extension CheckedProgram: CompilerOutput {
    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}
