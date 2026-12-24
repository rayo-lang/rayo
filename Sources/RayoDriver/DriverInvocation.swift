import ArgumentParser
import RayoCLI

/// A driver command with its source path and build settings.
struct DriverInvocation {
    enum Command {
        case check
        case build
        case run
    }

    let command: Command
    let mode: BuildMode
    let linker: Linker
    let path: String

    init(_ arguments: borrowing [String]) throws {
        // Find the subcommand and its arguments.
        var parsed = try HelpRequest.parsing(arguments) { try Rayo.parseAsRoot($0) }

        // Only build and run accept build settings.
        let options: BuildOptions
        switch parsed {
        case let check as Check:
            command = .check
            path = check.file
            mode = .release
            linker = .lld
            return
        case let build as Build:
            command = .build
            options = build.options
        case let run as Run:
            command = .run
            options = run.options
        case is Rayo:
            throw ValidationError("Choose a subcommand.")
        default:
            // ArgumentParser implements help as a command that throws a clean exit.
            try parsed.run()
            throw ValidationError("Expected a subcommand.")
        }

        // Apply the same defaults to both commands.
        path = options.file
        mode = options.modes.first ?? .release
        linker = options.linkers.first ?? BuildOptions.defaultLinker
    }

    /// Writes the help that `error` asks for, or what is wrong with the arguments, to `streams`, and returns the code
    /// that `rayo` exits with.
    static func report(_ error: borrowing any Error, on streams: borrowing StandardStreams) -> Int32 {
        // End the message on its own line, including the top-level help screen.
        let text = Rayo.fullMessage(for: copy error)
        let message = text.hasSuffix("\n") ? text : text + "\n"

        // Send help to standard output and invalid arguments to standard error.
        guard Rayo.exitCode(for: copy error) == .success else {
            streams.writeError(message)
            return 2
        }
        streams.writeOutput(message)
        return 0
    }

    private struct Rayo: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check, build, or run a Rayo program.",
            subcommands: [Check.self, Build.self, Run.self],
            helpNames: HelpRequest.names,
        )
    }

    private struct Check: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Report errors and warnings without building.",
            usage: "rayo check [--] <file>",
        )

        @Argument(help: "The Rayo source file. Use -- before a name that starts with a dash.") var file: String
    }

    private struct Build: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write an executable beside the source file.",
            usage: "rayo build [<options>] [--] <file>",
        )

        @OptionGroup var options: BuildOptions
    }

    private struct Run: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Compile and run the program.",
            usage: "rayo run [<options>] [--] <file>",
        )

        @OptionGroup var options: BuildOptions
    }

    private struct BuildOptions: ParsableArguments {
        static let defaultLinker = Linker.lld

        @Flag var modes: [BuildMode] = []

        @Option(name: .customLong("linker"), help: "Select the linker. (default: \(Self.defaultLinker.rawValue))")
        var linkers: [Linker] = []

        @Argument(help: "The Rayo source file. Use -- before a name that starts with a dash.")
        var file: String

        func validate() throws {
            try modes.requireAtMostOne("build modes")
            try linkers.requireAtMostOne("linkers")
        }
    }
}
