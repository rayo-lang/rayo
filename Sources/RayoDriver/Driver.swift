import Foundation
import RayoLLVMInstall

/// Checks, builds and runs Rayo programs using the host toolchain.
public enum Driver {
    /// Runs a command on `streams` with the supplied compiler and environment, and returns the code to exit with. Pass
    /// the arguments after `rayo` and list linker locations in search order. Cancelling the task ends the process the
    /// command is running and removes its temporary files. A command that one of `stopRequests` stops ends this process
    /// the same way.
    public static func run(
        _ arguments: consuming [String],
        compiler: consuming URL,
        streams: consuming StandardStreams,
        environment: consuming [String: String] = ProcessInfo.processInfo.environment,
        linkTools: consuming [LinkTools] = [.installed],
        stopRequests: consuming StopRequests? = nil,
    ) async -> Int32 {
        // Handle help and invalid arguments before starting any tools.
        let invocation: DriverInvocation
        do {
            invocation = try DriverInvocation(arguments)
        } catch {
            return DriverInvocation.report(error, on: streams)
        }

        // Configure the host tools with the selected linker and process settings.
        let toolchain = Toolchain(
            compiler: compiler,
            linkTools: linkTools,
            linker: invocation.linker,
            streams: copy streams,
            environment: environment,
            stopRequests: copy stopRequests,
        )
        let command = CommandRun(invocation: consume invocation, toolchain: consume toolchain)

        // Run the command, letting a request to stop cancel it.
        let result = if let stopRequests {
            await stopRequests.run { await command.result() }
        } else {
            await command.result()
        }

        // Give the code the command ends with, or say why it stopped.
        return switch result {
        case .success(let exitCode):
            exitCode
        case .failure(let error):
            report(error, on: streams)
        }
    }

    /// Writes why a command stopped with `error` to `streams`, unless `rayoc` has said it, and returns the code that
    /// `rayo` exits with.
    private static func report(_ error: borrowing CommandError, on streams: borrowing StandardStreams) -> Int32 {
        if let message = error.message {
            streams.writeError("rayo: \(message)\n")
        }
        return error.exitCode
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

        /// Runs the command, and returns the code that `rayo` exits with, or why the command stopped.
        func result() async -> Result<Int32, CommandError> {
            await Result { () async throws(CommandError) in try await run() }
        }

        /// Runs the command, and returns the code that `rayo` exits with.
        private func run() async throws(CommandError) -> Int32 {
            switch invocation.command {
            case .check:
                try await check()
            case .build:
                try await build()
            case .run:
                try await runProgram()
            }
        }

        /// Checks the file without producing an executable, and returns the exit code of a file without errors.
        private func check() async throws(CommandError) -> Int32 {
            try await toolchain.check(invocation.path)
            return 0
        }

        /// Compiles the file to an executable beside it, and returns the exit code of a build that worked.
        private func build() async throws(CommandError) -> Int32 {
            // Validate the destination before compiling.
            let executable = try executable(building: invocation.path)

            // Link while the temporary object file still exists.
            try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.link(objectFile, to: executable)
            }
            return 0
        }

        /// Compiles the file and runs the program, and returns its exit code.
        private func runProgram() async throws(CommandError) -> Int32 {
            // Link and run the program while the temporary object file still exists.
            try await toolchain.compile(invocation.path, mode: invocation.mode) {
                objectFile throws(CommandError) in try await toolchain.linkAndRun(objectFile)
            }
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
}
