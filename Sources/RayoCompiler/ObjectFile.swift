import RayoIR
import RayoLLVM

/// An executable ready to emit once the compiler has checked its diagnostics.
struct ObjectFile: CompilerOutput {
    let executable: IRExecutable
    let path: String
    let build: Build

    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) throws(CompilationError) {
        let bytes = try Compiler.objectCode(of: executable, build: build, sourcePath: sourcePath)
        try Compiler.write(bytes, to: path, writeFile: writeFile)
    }
}
