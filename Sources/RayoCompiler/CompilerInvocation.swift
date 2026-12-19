import RayoLLVM

/// A source file and the single operation requested from `rayoc`.
public struct CompilerInvocation: ~Copyable {
    public enum Output: Sendable {
        /// Stop after parsing and report syntax errors.
        case parse
        /// Check names, types, and ownership without generating object code.
        case check
        /// Print the selected representation if all checks pass.
        case dump(Dump)
        /// Write object code using the selected debug or release mode.
        case objectFile(path: String, build: Build)
    }

    /// The program representation to print after checking succeeds.
    public enum Dump: String, CaseIterable, Sendable {
        /// The program after name resolution and type checking.
        case checked
        /// Rayo IR after ownership checking.
        case ir
    }

    let output: Output
    let path: String

    public init(path: consuming String, output: consuming Output) {
        self.path = consume path
        self.output = consume output
    }
}
