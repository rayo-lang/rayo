import RayoCheckedModule
import RayoIR
import RayoSema

// Both --parse and --check report only diagnostics.
extension ParsedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}

extension IRModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}

// --emit=checked prints the typed module once ownership checks pass.
extension CheckedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}
