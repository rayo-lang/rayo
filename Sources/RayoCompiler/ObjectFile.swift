/// Object bytes and the destination requested by the caller.
struct ObjectFile: CompilerOutput {
    let bytes: [UInt8]
    let path: String

    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError) {
        guard files.write(bytes, to: path) else {
            throw .cannotWrite(path)
        }
    }
}
