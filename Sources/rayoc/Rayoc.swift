import ArgumentParser
import RayoCLI
import RayoCompiler

extension CompilerInvocation.Dump: ExpressibleByArgument {}

/// The module inputs and output options accepted by `rayoc`.
struct Rayoc: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Choose one operation. Build modes apply only to an object file.",
        usage: "rayoc [<options>] [--] <file> ...",
    )

    @Flag private var checks: [CheckOnly] = []

    @Option(name: .customLong("emit"), help: .init("Print the checked program or Rayo IR.", valueName: "format"))
    private var dumps: [CompilerInvocation.Dump] = []

    @Option(
        name: .customShort("o"),
        parsing: .unconditionalSingleValue,
        help: .init("Write object code for the host.", valueName: "object"),
    )
    private var objects: [String] = []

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
        try checks.requireAtMostOne()
        try dumps.requireAtMostOne()
        try objects.requireAtMostOne()
        try modes.requireAtMostOne()
        try products.requireAtMostOne()
        try moduleNames.requireAtMostOne()

        // An object needs a path to write it to.
        guard objects.first != "" else {
            throw ValidationError("Name the object file to write.")
        }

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
        switch (checks.first, dumps.first, objects.first) {
        case (nil, nil, let path?):
            .objectFile(path: path, build: modes.first == .debug ? .debug : .release)
        case _ where !modes.isEmpty && objects.isEmpty:
            throw ValidationError("Build modes require an object file to write.")
        case (.parse?, nil, nil):
            .parse
        case (.check?, nil, nil):
            .check
        case (nil, let dump?, nil):
            .dump(dump)
        default:
            throw ValidationError("Choose exactly one operation.")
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
