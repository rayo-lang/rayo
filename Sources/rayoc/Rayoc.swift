import ArgumentParser
import RayoCLI
import RayoCompiler

extension CompilerInvocation.Dump: ExpressibleByArgument {}

/// The module inputs and output options accepted by `rayoc`.
struct Rayoc: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Choose one operation. Build modes apply only to -o.")

    @Flag(name: .customLong("parse"), help: "Report syntax errors only.") var parseOnly = false
    @Flag(help: "Check the program without generating code.") var check = false
    @Option(help: .init("Print the checked program or Rayo IR.", valueName: "format"))
    var emit: CompilerInvocation.Dump?
    @Option(name: .customShort("o"), help: .init("Write object code for the host.", valueName: "object"))
    var object: String?
    @Flag var mode: BuildMode?
    @Flag(help: "Build a library where main is an ordinary function.") var library = false
    @Option(help: "The module name used in qualified names and symbols.") var moduleName = "main"
    @Argument(help: "The first Rayo source file.") var file: String
    @Argument(help: "Other source files in the same module.") var additionalFiles: [String] = []

    func validate() throws {
        guard moduleName != "std", let first = moduleName.first, first.isLetter || first == "_",
              moduleName.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            throw ValidationError("Choose a module identifier other than 'std'.")
        }
    }

    func output() throws(ValidationError) -> CompilerInvocation.Output {
        switch (parseOnly, check, emit, object) {
        case (false, false, nil, let path?):
            .objectFile(path: path, build: mode == .debug ? .debug : .release)
        case _ where mode != nil && object == nil:
            throw ValidationError("Build modes require -o.")
        case (true, false, nil, nil):
            .parse
        case (false, true, nil, nil):
            .check
        case (false, false, let dump?, nil):
            .dump(dump)
        default:
            throw ValidationError("Choose exactly one of --parse, --check, --emit, or -o.")
        }
    }
}
