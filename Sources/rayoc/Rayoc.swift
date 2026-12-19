import ArgumentParser
import RayoCLI
import RayoCompiler

extension CompilerInvocation.Dump: ExpressibleByArgument {}

/// The source file and output options accepted by `rayoc`.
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
    @Argument(help: "The Rayo source file. Use -- before a name that starts with a dash.") var file: String

    func output() throws(ValidationError) -> CompilerInvocation.Output {
        switch (parseOnly, check, emit, object) {
        case (false, false, nil, let path?):
            .objectFile(path: path, build: mode == .debug ? .debug : .release)
        case _ where mode != nil && object == nil:
            throw ValidationError("Build modes require -o.")
        case (true, false, nil, nil): .parse
        case (false, true, nil, nil): .check
        case (false, false, let dump?, nil): .dump(dump)
        default: throw ValidationError("Choose exactly one of --parse, --check, --emit, or -o.")
        }
    }
}
