import RayoIR
import RayoSource
import RayoLLVM

/// A module ready to emit once the compiler has checked its diagnostics.
struct ObjectFile: CompilerOutput {
    let product: BuildProduct
    let path: String
    let build: Build

    func deliver(
        to result: inout CompilerResult, paths: borrowing SourcePaths, files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError) {
        let bytes = try Compiler.objectCode(of: product, build: build, paths: paths)
        guard files.write(bytes, to: path) else {
            throw .cannotWrite(path)
        }
    }
}
