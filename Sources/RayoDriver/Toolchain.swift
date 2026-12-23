#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#endif
import Foundation
import RayoCLI
import RayoLLVMInstall

/// The host tools that compile a source file, link its object code into an executable, and run it.
struct Toolchain {
    /// The `rayoc` that compiles.
    var compiler: URL
    /// Where a link looks for each tool it runs, in order: it runs the tool from the first that holds it.
    var linkTools: [LinkTools]
    var linker: Linker
    /// Where what `rayoc` and a program write goes.
    var output: ProcessOutput
    /// The environment that `rayoc`, clang and a program run in.
    var environment: [String: String]
    /// What may stop the command, where the command is the whole work of this process.
    var stopRequests: StopRequests?

    /// Has `rayoc` check the source file at `path`, and returns what `rayoc` wrote to its standard error, where
    /// `output` captures it.
    func check(_ path: consuming String) async throws(CommandError) -> String {
        try await runCompiler(["--check", "--", path])
    }

    /// Has `rayoc` compile the source file at `path` to object code in `mode`, and runs `body` on the object file,
    /// which is removed once `body` ends. Returns what `body` returns, and what `rayoc` wrote to its standard error,
    /// where `output` captures it.
    func compile<Value>(
        _ path: borrowing String,
        mode: borrowing BuildMode,
        _ body: borrowing (URL) async throws(CommandError) -> Value,
    ) async throws(CommandError) -> (value: Value, errors: String) {
        // `rayoc` names each mode by an option of its own.
        let modeOption = mode.rawValue

        // Compile and run the body while the directory is there.
        return try await Self.withTemporaryDirectory { directory throws(CommandError) in
            // Have `rayoc` write the object file inside the directory, so it goes with the directory.
            let objectFile = directory.appendingPathComponent("program.o")
            let errors = try await runCompiler([modeOption, "-o", objectFile.path, "--", copy path])

            // Run the body on the object file; what `rayoc` wrote comes before why the body stopped, if it did.
            do throws(CommandError) {
                return (try await body(objectFile), errors)
            } catch {
                // A body that stops does so after what `rayoc` wrote.
                throw error.after(errors)
            }
        }
    }

    /// Links the object file at `objectFile` with the C library into an executable at `executable`.
    func link(_ objectFile: borrowing URL, to executable: borrowing URL) async throws(CommandError) {
        // A link needs clang, which drives it, so a missing clang stops it; then the arguments that have clang run
        // the linker asked for.
        let clangs = linkTools.map(\.clang)
        guard let clang = clangs.first(where: Self.isExecutableFile) else {
            throw .failed("can't find clang at \(Self.listing(clangs))")
        }
        let linkerArguments = try await linkerArguments()

        // Have clang link the object file into the executable.
        let arguments = linkerArguments + Self.stackArguments + [objectFile.path, "-o", executable.path]
        let run = try await runCapturingOutput(clang, arguments: arguments)
        try stopIfInterrupted(run.termination)

        // Go on where clang linked, and else say that it failed, or how it ended where it didn't exit on its own.
        let failure: String
        switch run.termination {
        case .exited(0):
            return
        case .exited:
            failure = "clang failed"
        case .signaled, .raisedException:
            failure = "clang \(run.termination)"
        }

        // Show what clang wrote, if anything, without its last newline, which on Windows may be two characters.
        let errors = run.errors.last?.isNewline == true ? String(run.errors.dropLast()) : run.errors
        throw .failed(errors.isEmpty ? failure : "\(failure):\n\(errors)")
    }

    /// Links the object file at `objectFile` into a temporary executable, runs it, and removes it.
    func linkAndRun(_ objectFile: consuming URL) async throws(CommandError) -> CommandResult {
        try await Self.withTemporaryDirectory { directory throws(CommandError) in
            // Link the executable inside the directory, so it goes with the directory once the run ends.
            let executable = directory.appendingPathComponent(Executable.fileName("program"))
            try await link(objectFile, to: executable)

            // Run it, and give how it ended and what of its output was captured.
            let run = try await runProgram(executable)
            return CommandResult(
                exitCode: run.termination.exitCode,
                output: run.output,
                errors: run.errors,
            )
        }
    }

    /// Runs the user's program at `executable` to completion, with what it writes captured or sent on as `output`
    /// asks.
    private func runProgram(_ executable: consuming URL) async throws(CommandError) -> ProcessRun {
        // A program whose output is captured isn't attached to the terminal.
        guard output == .inherited else {
            return try await runCapturingOutput(executable)
        }

        // Take the interrupts typed at the terminal back once the program has ended.
        defer {
            stopRequests?.takeInterruptsBack()
        }

        // An attached program gets those interrupts, which are its own while it runs.
        let program = childProcess(executable, arguments: [])
        let termination = try await runToEnd(consume program) { stopRequests?.leaveInterruptsToProgram() }
        return ProcessRun(termination: termination, output: "", errors: "")
    }

    /// Runs `rayoc` with `arguments`, and returns what it wrote to its standard error, where `output` captures it,
    /// or fails as `rayoc` ended when it doesn't compile the file.
    private func runCompiler(_ arguments: consuming [String]) async throws(CommandError) -> String {
        // Without `rayoc` there is nothing to compile with.
        guard Self.isExecutableFile(compiler) else {
            throw .failed("can't find rayoc at '\(compiler.path)'")
        }

        // Run `rayoc`, and go on or stop as it ended.
        let run = try await runSendingOutput(compiler, arguments: arguments)
        try stopIfInterrupted(run.termination)
        switch run.termination {
        // A `rayoc` that compiled the file leaves the command to go on.
        case .exited(0):
            return run.errors
        // A file that `rayoc` doesn't compile ends the command as `rayoc` ended.
        case .exited(let exitCode):
            throw .compileFailed(exitCode: exitCode, errors: run.errors)
        // A `rayoc` that a signal or an exception ended couldn't say so, so `rayo` says how it ended.
        case .signaled, .raisedException:
            throw .compileFailed(
                exitCode: run.termination.exitCode,
                errors: run.errors + "rayo: rayoc \(run.termination)\n",
            )
        }
    }

    /// Finds `linker`, and returns the arguments that have clang link with it.
    private func linkerArguments() async throws(CommandError) -> [String] {
        switch linker {
        // LLD runs from the first of the link tools that holds it.
        case .lld:
            // A missing LLD is reported with the ways to install it or to link without it.
            let llds = linkTools.map(\.lld)
            guard let lld = llds.first(where: Self.isExecutableFile) else {
                throw .failed("""
                    can't find LLD at \(Self.listing(llds)): install LLD \(LLVMInstall.majorVersion), run \
                    'swift package purge-cache' and build rayo again, or link with --linker=platform
                    """)
            }
            #if os(Windows)
            // clang's driver for MSVC takes no --ld-path, and finds a linker that -fuse-ld names by its path under
            // a name with the target's triple before it. It looks for `lld-link` first in the directories -B names.
            return ["-fuse-ld=lld", "-B\(lld.deletingLastPathComponent().path)"]
            #else
            // clang chooses the arguments it gives the linker by -fuse-ld, and runs the linker --ld-path names.
            return ["-fuse-ld=lld", "--ld-path=\(lld.path)"]
            #endif
        // The platform's linker is found where the platform keeps it.
        case .platform:
            #if os(Windows)
            // clang runs the `link.exe` of the Visual Studio whose libraries it links, not one on the search path.
            return ["-fuse-ld=link"]
            #else
            // clang runs the `ld` that --ld-path names, which is where the platform keeps its linker.
            return ["-fuse-ld=ld", "--ld-path=\(try await platformLinker().path)"]
            #endif
        }
    }

    #if !os(Windows)
    /// Finds the platform's linker: on macOS, the `ld` of the developer tools `xcrun` selects, or `/usr/bin/ld`
    /// where it selects none; on Linux, `/usr/bin/ld`. Never an `ld` the search path happens to hold first.
    private func platformLinker() async throws(CommandError) -> URL {
        // Find where the platform keeps its linker.
        #if canImport(Darwin)
        let found = try? await runCapturingOutput(URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["--find", "ld"])
        let path = found.flatMap { found in
            found.termination == .exited(0) ? found.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        let linker = URL(fileURLWithPath: path ?? "/usr/bin/ld")
        #else
        let linker = URL(fileURLWithPath: "/usr/bin/ld")
        #endif

        // A linker that isn't there, or can't be run, links nothing.
        guard Self.isExecutableFile(linker) else {
            throw .failed("can't find the platform's linker at '\(linker.path)'")
        }
        return linker
    }
    #endif

    // What every link gives the linker for the size of a program's main thread's stack.
    #if os(Windows)
    // Windows reserves 1 MiB where macOS and Linux give 8 MiB, and a debug build's frames are larger on x64 Windows,
    // which has each call reserve 32 bytes for its callee. A stack of 16 MiB lets a program recurse at least as deep.
    private static let stackArguments = ["-Wl,/STACK:16777216"]
    #else
    private static let stackArguments: [String] = []
    #endif

    /// The path of each of `places`, quoted and named once, in a list such as `'a' or 'b'`.
    private static func listing(_ places: borrowing [URL]) -> String {
        // Sets of link tools can share a place, which is still only one place that was looked in.
        var paths: [String] = []
        for place in copy places where !paths.contains(place.path) {
            paths.append(place.path)
        }

        // Quote each and join them.
        return paths
            .map { "'\($0)'" }
            .joined(separator: " or ")
    }

    /// Whether `url` names a file, not a directory, that can be run.
    private static func isExecutableFile(_ url: borrowing URL) -> Bool {
        // Find what is at the path.
        var isDirectory: ObjCBool = false
        let path = url.path
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)

        // A directory can be marked as executable too.
        return exists && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Runs `executable` to completion, with what it writes captured or sent on as `output` asks.
    private func runSendingOutput(
        _ executable: consuming URL,
        arguments: consuming [String] = [],
    ) async throws(CommandError) -> ProcessRun {
        switch output {
        case .captured:
            try await runCapturingOutput(executable, arguments: arguments)
        case .inherited:
            ProcessRun(termination: try await runAttached(executable, arguments: arguments), output: "", errors: "")
        }
    }

    /// Runs `executable` to completion, and returns how it ended and what it wrote.
    private func runCapturingOutput(
        _ executable: consuming URL,
        arguments: consuming [String] = [],
    ) async throws(CommandError) -> ProcessRun {
        try await Self.withTemporaryDirectory { directory throws(CommandError) in
            // Give each output stream a file, so that neither fills up and stalls the process while the other is read.
            let outputFile = directory.appendingPathComponent("stdout")
            let errorFile = directory.appendingPathComponent("stderr")

            // `FileManager.createFile` renames a temporary file into place, and returns false unreported where
            // Windows refuses the rename, so each file is written in place.
            try await runOnHost { try Data().write(to: outputFile) }
            try await runOnHost { try Data().write(to: errorFile) }

            // Run the process on those files, with nothing to read, and give what it wrote.
            var process = childProcess(copy executable, arguments: copy arguments)
            process.leadsProcessGroup = true
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = try await runOnHost { try FileHandle(forWritingTo: outputFile) }
            process.standardError = try await runOnHost { try FileHandle(forWritingTo: errorFile) }
            let termination = try await runToEnd(process)
            return ProcessRun(
                termination: termination,
                output: try await Self.text(of: outputFile),
                errors: try await Self.text(of: errorFile),
            )
        }
    }

    /// What a process wrote to `file`, with each part that isn't UTF-8 replaced by U+FFFD: a tool may write a path or
    /// a message in another encoding.
    private static func text(of file: consuming URL) async throws(CommandError) -> String {
        String(decoding: try await runOnHost { try Data(contentsOf: file) }, as: UTF8.self)
    }

    /// Runs `executable` to completion on `rayo`'s own standard input, output and error, and returns how it ended.
    private func runAttached(
        _ executable: consuming URL,
        arguments: consuming [String],
    ) async throws(CommandError) -> Termination {
        try await runToEnd(childProcess(executable, arguments: arguments))
    }

    /// Fails as cancelled where an interrupt ended a tool, as `termination` tells, and stops the command.
    private func stopIfInterrupted(_ termination: borrowing Termination) throws(CommandError) {
        if stopRequests?.receiveInterrupt(thatEndedTool: termination) == true {
            throw .cancelled
        }
    }

    /// Runs `process` to its end, and returns how it ended, or fails as cancelled where the command was. Calls
    /// `whenStarted` once the process runs.
    private func runToEnd(
        _ process: consuming ChildProcess,
        whenStarted: borrowing () -> Void = {},
    ) async throws(CommandError) -> Termination {
        // Start nothing for a command that has stopped.
        guard !Task.isCancelled else {
            throw .cancelled
        }

        // A process that was ended early tells nothing by how it ended.
        let ended = await Result { try await process.run(whenStarted: whenStarted) }
        guard !Task.isCancelled else {
            throw .cancelled
        }
        return try await runOnHost { try ended.get() }
    }

    /// The process that runs `executable` with `arguments` in the toolchain's environment, on `rayo`'s own standard
    /// input, output and error.
    private func childProcess(_ executable: consuming URL, arguments: consuming [String]) -> ChildProcess {
        ChildProcess(executable: executable, arguments: arguments, environment: environment)
    }

    /// Runs `body` on a new, empty directory, and removes the directory once `body` ends.
    private static func withTemporaryDirectory<Value>(
        _ body: borrowing (URL) async throws(CommandError) -> Value,
    ) async throws(CommandError) -> Value {
        // Make the directory, under a name that tells which process it belongs to and that no other takes.
        let name = "rayo-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try await runOnHost {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        // Run the body on it, and remove it whether the body returns or throws.
        defer {
            remove(directory)
        }
        return try await body(directory)
    }

    /// Removes the temporary `directory` and what it holds.
    private static func remove(_ directory: borrowing URL) {
        #if os(Windows)
        // A process that Ctrl-C ends as it ends `rayo` may hold a file open a moment longer, and Windows removes no
        // open file, so try again for up to a second.
        for _ in 0..<100 {
            if (try? FileManager.default.removeItem(at: copy directory)) != nil {
                return
            }
            Sleep(10)
        }
        #else
        try? FileManager.default.removeItem(at: copy directory)
        #endif
    }
}

/// How a process that `Toolchain` ran ended, and what it wrote, where that was captured.
private struct ProcessRun {
    var termination: Termination
    var output: String
    var errors: String
}

/// Runs `operation`, a call into the host's files or processes, and gives what it gives, or fails with the
/// description of the error it throws.
private func runOnHost<Value>(
    _ operation: borrowing () async throws -> Value,
) async throws(CommandError) -> Value {
    do {
        // Leave the work to the host.
        return try await operation()
    } catch {
        // The host's error stops the command, with the host's words for what went wrong.
        throw .failed(error.localizedDescription)
    }
}
