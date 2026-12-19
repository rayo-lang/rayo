import Foundation
import RayoLLVMInstall

/// The driver, `rayo`, which has the compiler, `rayoc`, compile a source file, and links and runs the program.
public enum Driver {
    /// Runs `rayo` with `arguments`, which exclude the program's name. It compiles with the `rayoc` at `compiler`,
    /// and `build` and `run` run each link tool from the first of `linkTools` that holds it; `environment` is the
    /// environment those tools and a program run in.
    public static func run(
        _ arguments: [String], compiler: URL, processOutput: ProcessOutput = .captured,
        environment: [String: String] = ProcessInfo.processInfo.environment, linkTools: [LinkTools] = [.installed],
    ) async -> CommandResult {
        let invocation: DriverInvocation
        do {
            invocation = try DriverInvocation(arguments)
        } catch {
            return DriverInvocation.message(for: error)
        }

        // Run the command the arguments ask for, with the host's tools.
        let toolchain = Toolchain(compiler: compiler, linkTools: linkTools, linker: invocation.linker,
                                  output: processOutput, environment: environment)
        let command = CommandRun(invocation: invocation, toolchain: toolchain)
        do {
            return try await command.result()
        } catch {
            // A command that stops is reported with why.
            return result(of: error)
        }
    }

    /// Returns the `rayoc` that `rayo` compiles with: the one `RAYOC` in `environment` names, or else the one
    /// beside `executable`, the `rayo` that runs.
    public static func compiler(in environment: [String: String], beside executable: URL) -> URL {
        // `RAYOC` names the compiler to use.
        if let path = environment["RAYOC"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return executable.deletingLastPathComponent().appendingPathComponent(Executable.fileName("rayoc"))
    }

    /// Returns where `rayo` looks for the tools a link runs, in order: beside `executable`, the `rayo` that runs, where
    /// a toolchain that bundles them keeps them, then in the LLVM install that `rayo` was built against.
    public static func linkTools(beside executable: URL) -> [LinkTools] {
        [LinkTools(in: executable.deletingLastPathComponent()), .installed]
    }

    /// The command an invocation asks for, run on the file it names, with the host's tools.
    private struct CommandRun {
        var invocation: DriverInvocation
        var toolchain: Toolchain

        func result() async throws(CommandError) -> CommandResult {
            switch invocation.command {
            case .check: try await check()
            case .build: try await build()
            case .run: try await runProgram()
            }
        }

        /// Checks the file, and writes nothing but what `rayoc` wrote.
        private func check() async throws(CommandError) -> CommandResult {
            let errors = try await toolchain.check(invocation.path)

            return CommandResult(exitCode: 0, output: "", errors: errors)
        }

        /// Compiles the file to an executable beside it, and writes nothing but what `rayoc` wrote.
        private func build() async throws(CommandError) -> CommandResult {
            let executable = try executable(building: invocation.path)

            let compiled = try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.link(objectFile, to: executable)
            }

            return CommandResult(exitCode: 0, output: "", errors: compiled.errors)
        }

        /// Compiles the file and runs it, and gives what the run gave, after what `rayoc` wrote.
        private func runProgram() async throws(CommandError) -> CommandResult {
            let compiled = try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.linkAndRun(objectFile)
            }

            return CommandResult(exitCode: compiled.value.exitCode, output: compiled.value.output,
                                 errors: compiled.errors + compiled.value.errors)
        }

        /// Returns the executable for the source at `path`: the same path without `.rayo`, and on Windows with
        /// `.exe`. Fails when `path` doesn't end in `.rayo`, or has no name before it.
        private func executable(building path: String) throws(CommandError) -> URL {
            // A path that doesn't end in '.rayo' isn't a source's, and where executables take no extension it would
            // name the source itself.
            guard path.hasSuffix(".rayo") else { throw .failed("'\(path)' doesn't end in '.rayo'") }
            let name = URL(fileURLWithPath: path).lastPathComponent.dropLast(".rayo".count)
            // An empty name, '.' or '..' names no program, and where executables take no extension it would name the
            // source's own directory.
            guard !name.isEmpty && name != "." && name != ".." else {
                throw .failed("'\(path)' has no name before '.rayo'")
            }
            return URL(fileURLWithPath: Executable.fileName(String(path.dropLast(".rayo".count))))
        }
    }

    /// Returns what `rayo` gives when a command stops with `error`.
    private static func result(of error: CommandError) -> CommandResult {
        switch error {
        // A file `rayoc` didn't compile ends the command as `rayoc` ended, with its errors.
        case .compileFailed(let exitCode, let errors):
            CommandResult(exitCode: exitCode, output: "", errors: errors)
        // A reason of rayo's own is shown as its message, after what `rayoc` wrote.
        case .failed(let message, let errors):
            CommandResult(exitCode: 1, output: "", errors: errors + "rayo: \(message)\n")
        }
    }
}
