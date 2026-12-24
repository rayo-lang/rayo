import RayoCheckedModule
import RayoIR
import RayoOwnership
import RayoSema

/// Deliver an accepted result to the command line or the file system.
protocol CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError)
}

// MARK: Diagnostics only

// --parse stops at the syntax trees.
extension ParsedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}

// --check stops at the ownership checks.
extension OwnershipCheckedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}

// MARK: Text dumps

extension CheckedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}

/// Request a printed IR dump while keeping ordinary checks silent.
struct IRDump: CompilerOutput {
    let module: IRModule

    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = IRPrinter.text(of: module)
    }
}

// MARK: Object code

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
