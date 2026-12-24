import ArgumentParser
import RayoCLI
import RayoCompiler

extension CompilerInvocation.Dump: ExpressibleByArgument {}

/// The module inputs and output options accepted by `rayoc`.
struct Rayoc: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Compile a module of Rayo source files. Choose one operation.",
        usage: "rayoc [<options>] [--] <file> ...",
        helpNames: HelpRequest.names,
    )

    @OptionGroup(title: "Operations")
    private var operation: Operation

    @Flag private var modes: [BuildMode] = []

    @Flag private var products: [LibraryProduct] = []

    @Option(
        name: .customLong("module-name"),
        help: .init(
            "The module name used in qualified names and symbols. (default: \(Self.defaultModuleName))",
            valueName: "name",
        ),
    )
    private var moduleNames: [String] = []

    @Argument(help: "The first Rayo source file. Use -- before a name that starts with a dash.")
    var file: String

    @Argument(help: "Other source files in the same module.")
    var additionalFiles: [String] = []

    private static let defaultModuleName = "main"

    var moduleName: String {
        moduleNames.first ?? Self.defaultModuleName
    }

    /// Whether the module is a library, where `main` is an ordinary function.
    var isLibrary: Bool {
        !products.isEmpty
    }

    func validate() throws {
        // Take each option once.
        try modes.requireAtMostOne("build modes")
        try products.requireAtMostOne("products")
        try moduleNames.requireAtMostOne("module names")

        // The module's name becomes a part of the names it declares.
        guard moduleName != "std",
              let first = moduleName.first,
              first.isLetter || first == "_",
              moduleName.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else {
            throw ValidationError("Choose a module identifier other than 'std'.")
        }
    }

    /// What the options ask `rayoc` to write.
    func output() throws(ValidationError) -> CompilerInvocation.Output {
        try operation.output(mode: modes.first)
    }
}

/// What `rayoc` is to do with the module, of which a command line chooses one.
private struct Operation: ParsableArguments {
    @Flag var checks: [CheckOnly] = []

    @Option(name: .customLong("emit"), help: .init("Print the checked program or Rayo IR.", valueName: "format"))
    var dumps: [CompilerInvocation.Dump] = []

    @Option(
        name: .customShort("o"),
        parsing: .unconditionalSingleValue,
        help: .init("Write object code for the host, in the build mode chosen.", valueName: "object"),
    )
    var objects: [String] = []

    func validate() throws {
        // Take each option once.
        try checks.requireAtMostOne("operations")
        try dumps.requireAtMostOne("dump formats")
        try objects.requireAtMostOne("object files")

        // An object needs a path to write it to.
        guard objects.first != "" else {
            throw ValidationError("The path of the object file is empty.")
        }
    }

    /// What the operation writes, in `mode` where the command line chose one.
    func output(mode: BuildMode?) throws(ValidationError) -> CompilerInvocation.Output {
        switch (checks.first, dumps.first, objects.first) {
        case (nil, nil, let path?):
            .objectFile(path: path, build: mode == .debug ? .debug : .release)
        case _ where mode != nil && objects.isEmpty:
            throw ValidationError("A build mode applies only where object code is written.")
        case (.parse?, nil, nil):
            .parse
        case (.check?, nil, nil):
            .check
        case (nil, let dump?, nil):
            .dump(dump)
        default:
            throw ValidationError("Choose exactly one of the operations that the help lists.")
        }
    }
}

/// The operations that report errors and write nothing.
private enum CheckOnly: EnumerableFlag {
    case parse
    case check

    static func help(for value: Self) -> ArgumentHelp? {
        switch value {
        case .parse:
            "Report syntax errors only."
        case .check:
            "Check the program without generating code."
        }
    }
}

/// The product that has to be asked for.
private enum LibraryProduct: EnumerableFlag {
    case library

    static func help(for value: Self) -> ArgumentHelp? {
        "Build a library where main is an ordinary function."
    }
}
