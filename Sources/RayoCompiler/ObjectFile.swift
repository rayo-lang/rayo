import RayoIR
import RayoLLVM

/// An executable ready to emit once the compiler has checked its diagnostics.
struct ObjectFile: CompilerOutput {
    let executable: IRExecutable
    let path: String
    let build: Build

    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError) {
        let bytes = try Compiler.objectCode(of: executable, build: build, sourcePath: sourcePath)
        guard files.write(bytes, to: path) else {
            throw .cannotWrite(path)
        }
    }
}
