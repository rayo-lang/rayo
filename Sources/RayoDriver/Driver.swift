import Foundation
import RayoLLVMInstall

/// Checks, builds and runs Rayo programs using the host toolchain.
public enum Driver {
    /// Runs a command with the supplied compiler and environment. Pass the arguments after `rayo` and list
    /// linker locations in search order. Cancelling the task ends the process the command is running and removes its
    /// temporary files. A command that one of `stopRequests` stops ends this process the same way.
    public static func run(
        _ arguments: consuming [String],
        compiler: consuming URL,
        processOutput: consuming ProcessOutput = .captured,
        environment: consuming [String: String] = ProcessInfo.processInfo.environment,
        linkTools: consuming [LinkTools] = [.installed],
        stopRequests: consuming StopRequests? = nil,
    ) async -> CommandResult {
        // Handle help and invalid arguments before starting any tools.
        let invocation: DriverInvocation
        do {
            invocation = try DriverInvocation(arguments)
        } catch {
            return DriverInvocation.message(for: error)
        }

        // Configure the host tools with the selected linker and process settings.
        let toolchain = Toolchain(
            compiler: compiler,
            linkTools: linkTools,
            linker: invocation.linker,
            output: processOutput,
            environment: environment,
            stopRequests: copy stopRequests,
        )
        let command = CommandRun(invocation: consume invocation, toolchain: consume toolchain)

        // Run the command, letting a request to stop cancel it.
        guard let stopRequests else {
            return await result(of: command)
        }
        return await stopRequests.run { await result(of: command) }
    }

    /// Runs `command`, and returns what `rayo` gives, whether the command finishes or stops with an error.
    private static func result(of command: borrowing CommandRun) async -> CommandResult {
        do {
            return try await command.result()
        } catch {
            return result(of: error)
        }
    }

    /// Returns the `rayoc` that `rayo` compiles with: the one `RAYOC` in `environment` names, or else the one
    /// beside `executable`, the `rayo` that runs.
    public static func compiler(
        in environment: borrowing [String: String],
        beside executable: borrowing URL,
    ) -> URL {
        // `RAYOC` names the compiler to use.
        if let path = environment["RAYOC"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }

        // Without it, a toolchain keeps the two together.
        return executable.deletingLastPathComponent().appendingPathComponent(Executable.fileName("rayoc"))
    }

    /// Returns where `rayo` looks for the tools a link runs, in order: beside `executable`, the `rayo` that runs, where
    /// a toolchain that bundles them keeps them, then in the LLVM install that `rayo` was built against.
    public static func linkTools(beside executable: borrowing URL) -> [LinkTools] {
        [LinkTools(in: executable.deletingLastPathComponent()), .installed]
    }

    /// The command an invocation asks for, run on the file it names, with the host's tools.
    private struct CommandRun {
        var invocation: DriverInvocation
        var toolchain: Toolchain

        func result() async throws(CommandError) -> CommandResult {
            switch invocation.command {
            case .check:
                try await check()
            case .build:
                try await build()
            case .run:
                try await runProgram()
            }
        }

        /// Return the compiler's diagnostics without producing an executable.
        private func check() async throws(CommandError) -> CommandResult {
            let errors = try await toolchain.check(invocation.path)
            return CommandResult(exitCode: 0, output: "", errors: errors)
        }

        /// Compiles the file to an executable beside it, and writes nothing but what `rayoc` wrote.
        private func build() async throws(CommandError) -> CommandResult {
            // Validate the destination before compiling.
            let executable = try executable(building: invocation.path)

            // Link while the temporary object file still exists.
            let compiled = try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.link(objectFile, to: executable)
            }

            // A successful build can still produce warnings.
            return CommandResult(exitCode: 0, output: "", errors: compiled.errors)
        }

        /// Forward the program's output and exit status.
        private func runProgram() async throws(CommandError) -> CommandResult {
            // Run the temporary executable before the toolchain removes it.
            let compiled = try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.linkAndRun(objectFile)
            }

            // Show compiler warnings before the program's own error output.
            return CommandResult(
                exitCode: compiled.value.exitCode,
                output: compiled.value.output,
                errors: compiled.errors + compiled.value.errors,
            )
        }

        /// Returns the executable for the source at `path`: the same path without `.rayo`, and on Windows with
        /// `.exe`. Fails when `path` doesn't end in `.rayo`, or has no name before it.
        private func executable(building path: consuming String) throws(CommandError) -> URL {
            // Require a source extension so the executable cannot overwrite the source.
            guard path.hasSuffix(".rayo") else {
                throw .failed("'\(path)' doesn't end in '.rayo'")
            }

            // Reject names that would resolve to a directory after removing the extension.
            let name = URL(fileURLWithPath: path).lastPathComponent.dropLast(".rayo".count)
            guard !name.isEmpty && name != "." && name != ".." else {
                throw .failed("'\(path)' has no name before '.rayo'")
            }

            // Keep the source directory and use the platform's executable suffix.
            return URL(fileURLWithPath: Executable.fileName(String(path.dropLast(".rayo".count))))
        }
    }

    /// Returns what `rayo` gives when a command stops with `error`.
    private static func result(of error: consuming CommandError) -> CommandResult {
        switch error {
        // A file `rayoc` didn't compile ends the command as `rayoc` ended, with its errors.
        case .compileFailed(let exitCode, let errors):
            CommandResult(exitCode: exitCode, output: "", errors: errors)
        // A reason of rayo's own is shown as its message, after what `rayoc` wrote.
        case .failed(let message, let errors):
            CommandResult(exitCode: 1, output: "", errors: errors + "rayo: \(message)\n")
        // Whoever cancelled the command knows why.
        case .cancelled:
            CommandResult(exitCode: 1, output: "", errors: "rayo: the command was cancelled\n")
        }
    }
}
