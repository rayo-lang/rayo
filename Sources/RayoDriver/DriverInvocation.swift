import ArgumentParser
import RayoCLI

/// A driver command with its source path and build settings.
struct DriverInvocation {
    enum Command {
        case check, build, run
    }

    let command: Command
    let mode: BuildMode
    let linker: Linker
    let path: String

    init(_ arguments: borrowing [String]) throws {
        // Catch repeated options before the parser discards earlier values.
        let prepared = try CommandOptions.driver.prepare(arguments)
        var parsed = try Rayo.parseAsRoot(prepared)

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
        mode = options.mode ?? .release
        linker = options.linker
    }

    static func message(for error: any Error) -> CommandResult {
        // End the message on its own line, including the top-level help screen.
        let text = Rayo.fullMessage(for: error)
        let message = text.hasSuffix("\n") ? text : text + "\n"

        // Send help to standard output and invalid arguments to standard error.
        return if Rayo.exitCode(for: error) == .success {
            CommandResult(exitCode: 0, output: message, errors: "")
        } else {
            CommandResult(exitCode: 2, output: "", errors: message)
        }
    }

    private struct Rayo: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check, build, or run a Rayo program.", subcommands: [Check.self, Build.self, Run.self])
    }

    private struct Check: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Report errors and warnings without building.")

        @Argument(help: "The Rayo source file. Use -- before a name that starts with a dash.") var file: String
    }

    private struct Build: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Write an executable beside the source file.")

        @OptionGroup var options: BuildOptions
    }

    private struct Run: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Compile and run the program.")

        @OptionGroup var options: BuildOptions
    }

    private struct BuildOptions: ParsableArguments {
        @Flag var mode: BuildMode?
        @Option(help: "Select the linker.") var linker: Linker = .lld
        @Argument(help: "The Rayo source file. Use -- before a name that starts with a dash.") var file: String
    }
}
