import RayoCheckedModule
import RayoLLVM
import RayoSema
import RayoSyntax

/// The files in one module and the operation requested from `rayoc`.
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

    /// The module representation to print after checking succeeds.
    public enum Dump: String, CaseIterable, Sendable {
        /// The module after name resolution and type checking.
        case checked
        /// Rayo IR after ownership checking.
        case ir
    }

    let output: Output
    let paths: [String]
    let moduleName: ModuleName
    let product: ProductKind?

    /// Compile the listed files together. Object output defaults to an executable.
    public init(
        path: consuming String,
        additionalFiles: consuming [String] = [],
        moduleName: consuming ModuleName = .main,
        product: consuming ProductKind? = nil,
        output: consuming Output,
    ) {
        paths = [consume path] + additionalFiles
        self.moduleName = consume moduleName
        self.product = consume product
        self.output = consume output
    }

    /// Whether a module can take `name`: an identifier, since it qualifies the names the module declares, other than
    /// the name of std's module.
    public static func canNameModule(_ name: borrowing String) -> Bool {
        Identifier.isSpelled(by: name) && name != ModuleName.std.description
    }
}
