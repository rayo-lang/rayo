import Foundation
import Testing
import RayoDriver
import RayoLLVMInstall
#if os(Windows)
import WinSDK
#endif

/// Marks the bundle these tests build into, so that its place on disk can be found.
private final class TestBundle {}

/// The executable `name` that the package's build puts beside these tests: `rayo`, `rayoc` or `tool-stand-in`.
func builtProduct(_ name: borrowing String) -> URL {
    // Find the folder of the build. On macOS the tests are an `.xctest` bundle beside the products; elsewhere they are
    // an executable among them.
    let bundle = Bundle(for: TestBundle.self).bundleURL
    let products = bundle.pathExtension == "xctest" ? bundle.deletingLastPathComponent() : bundle

    // An executable's name has an ending on Windows.
    return products.appendingPathComponent(Executable.fileName(name))
}

/// Makes `directory`, copies the built `rayo` into it, and returns the copy, which looks for its tools there.
func copyRayo(into directory: borrowing URL) throws -> URL {
    // Make the directory.
    try FileManager.default.createDirectory(at: copy directory, withIntermediateDirectories: true)
    let rayo = directory.appendingPathComponent(Executable.fileName("rayo"))

    #if os(Windows)
    // A process started meanwhile inherits only the handles marked for it, so none holds the copy open for writing.
    try FileManager.default.copyItem(at: builtProduct("rayo"), to: rayo)
    #else
    // Linux runs no file that is open for writing. A process that another test starts while this one copies would hold
    // the copy open for a moment, so a process of its own does the copying.
    let copying = Process()
    copying.executableURL = URL(fileURLWithPath: "/bin/cp")
    copying.arguments = [builtProduct("rayo").path, rayo.path]
    try copying.run()

    // The copy is whole once that process ends.
    copying.waitUntilExit()
    try #require(copying.terminationStatus == 0)
    #endif

    // Hand the copy to the test.
    return rayo
}

/// Runs the `rayo` at `executable`, the built one unless another is named, with `arguments` in `directory`, as a user
/// would there, and gives what it exits with and what it writes. A run that can't start is recorded as an issue, and
/// gives exit code -1.
func rayo(
    _ arguments: borrowing [String],
    in directory: consuming URL,
    running executable: consuming URL = builtProduct("rayo"),
) -> CommandResult {
    do {
        // Run `rayo` there, and give what it wrote.
        let files = try OutputFiles(in: directory)
        let exitCode = try runProcess(
            executable,
            arguments,
            in: directory,
            output: files.output,
            errors: files.errors,
        )
        return try files.result(exitCode: exitCode)
    } catch {
        // A test that expects any other result fails too.
        Issue.record(error)
        return CommandResult(exitCode: -1, output: "", errors: "")
    }
}

/// Runs `rayo` with `arguments` in this process, with a `compiler`, an `environment` and `linkTools` of the test's
/// own, and gives what it exits with and what it writes. The command has `input` for its standard input, which is
/// empty unless given. A run that can't start is recorded as an issue, and gives exit code -1.
func rayoInThisProcess(
    _ arguments: consuming [String],
    compiler: consuming URL,
    input: consuming FileHandle = .nullDevice,
    environment: consuming [String: String] = ProcessInfo.processInfo.environment,
    linkTools: consuming [LinkTools] = [.installed],
) async -> CommandResult {
    do {
        // Make the files the command writes to in a directory of their own.
        let directory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let files = try OutputFiles(in: directory)

        // Run it on them, as the tool runs it on its own streams, and give what it wrote.
        let exitCode = await Driver.run(
            arguments,
            compiler: compiler,
            streams: StandardStreams(input: input, output: files.output, error: files.errors),
            environment: environment,
            linkTools: linkTools,
        )
        return try files.result(exitCode: exitCode)
    } catch {
        // A test that expects any other result fails too.
        Issue.record(error)
        return CommandResult(exitCode: -1, output: "", errors: "")
    }
}

/// Runs the built `rayo` with both output streams going to one file, and gives its exit code and all it wrote, in
/// order. A run that can't start is recorded as an issue, and gives exit code -1.
func rayoWritingToOneFile(
    _ arguments: borrowing [String],
    in directory: consuming URL,
) -> (exitCode: Int32, written: String) {
    do {
        // One handle takes both streams, so that each writes where the other stopped.
        let file = try emptyFile(for: "stdout-and-stderr", in: directory)
        let written = try FileHandle(forWritingTo: file)
        let exitCode = try runProcess(builtProduct("rayo"), arguments, in: directory, output: written, errors: written)

        // The file is read once this process holds it open no longer.
        try written.close()
        return (exitCode, try String(contentsOf: file, encoding: .utf8))
    } catch {
        // A test that expects any other result fails too.
        Issue.record(error)
        return (-1, "")
    }
}

/// Makes an empty file in `directory` for a run's `stream` to be written to, and returns it.
func emptyFile(for stream: borrowing String, in directory: borrowing URL) throws -> URL {
    // The name is this call's own: Windows won't rewrite a file while another process, such as a child of an earlier
    // call or a virus scanner, holds it open.
    let file = directory.appendingPathComponent(".rayo-\(UUID().uuidString)-\(stream)")

    // `FileManager.createFile` renames a temporary file into place, and returns false unreported where Windows
    // refuses the rename, so the file is written in place.
    try Data().write(to: file)
    return file
}

/// Runs `executable` with `arguments` in `directory`, writing its standard output to `output` and its standard error
/// to `errors`, and gives the code it exits with.
private func runProcess(
    _ executable: consuming URL,
    _ arguments: borrowing [String],
    in directory: consuming URL,
    output: consuming FileHandle,
    errors: consuming FileHandle,
) throws -> Int32 {
    // Describe the run.
    let process = Process()
    process.executableURL = executable
    process.arguments = copy arguments
    process.currentDirectoryURL = directory
    process.standardOutput = output
    process.standardError = errors

    // Run it to its end.
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

#if os(Windows)
/// Runs the `rayo` at `executable`, the built one unless another is named, with `arguments` in `directory` and
/// `environment`, on a console of its own with no window, so that a console event raised there reaches no process of
/// these tests, and gives the code it exits with. `arguments` must need no quotes.
func rayoOnConsoleOfItsOwn(
    _ arguments: [String],
    in directory: URL,
    environment: [String: String],
    running executable: URL = builtProduct("rayo"),
) throws -> DWORD {
    try runRayo(
        arguments,
        in: directory,
        environment: environment,
        running: executable,
        creationFlags: DWORD(CREATE_NO_WINDOW),
        startupFlags: 0,
    )
}

/// Runs the `rayo` at `executable` with `arguments` in `directory` and `environment`, with no standard input, and
/// gives the code it exits with. A process without a console can't have only some standard handles, so it has no
/// standard output or error either. `arguments` must need no quotes.
func rayoWithoutStandardInput(
    _ arguments: [String], in directory: URL, environment: [String: String], running executable: URL,
) throws -> Int32 {
    // Windows gives a process that has a console the console's handles in place of empty ones, so `rayo` has none,
    // and its startup information names empty standard handles.
    let code = try runRayo(arguments, in: directory, environment: environment, running: executable,
                           creationFlags: DWORD(DETACHED_PROCESS), startupFlags: DWORD(STARTF_USESTDHANDLES))
    return Int32(bitPattern: code)
}

/// Runs the `rayo` at `executable` with `arguments` in `directory` and `environment`, started with `creationFlags` and
/// with startup information of `startupFlags`, and gives the code it exits with. `arguments` must need no quotes.
private func runRayo(
    _ arguments: [String], in directory: URL, environment: [String: String], running executable: URL,
    creationFlags: DWORD, startupFlags: DWORD,
) throws -> DWORD {
    // Windows takes the command line as one string, and the environment as one block of `name=value` strings, each
    // ended by a 0, then a 0 that ends the block, sorted by name in any case.
    var commandLine = Array((["\"\(executable.path)\""] + arguments).joined(separator: " ").utf16) + [0]
    let block = environment.sorted { $0.key.uppercased() < $1.key.uppercased() }
        .map { "\($0.key)=\($0.value)\0" }.joined() + "\0"

    // Start `rayo`, inheriting no handle of these tests.
    var startup = STARTUPINFOW()
    startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
    startup.dwFlags = startupFlags
    var started = PROCESS_INFORMATION()
    let didStart = block.withCString(encodedAs: UTF16.self) { block in
        directory.path.withCString(encodedAs: UTF16.self) { directory in
            CreateProcessW(nil, &commandLine, nil, nil, false, creationFlags | DWORD(CREATE_UNICODE_ENVIRONMENT),
                           UnsafeMutableRawPointer(mutating: block), directory, &startup, &started)
        }
    }
    try #require(didStart, "rayo didn't start: Windows error \(GetLastError())")
    defer {
        CloseHandle(started.hThread)
        CloseHandle(started.hProcess)
    }

    // Wait for `rayo` to end, and give its exit code; a `rayo` that hasn't ended in five minutes is stopped, and
    // fails the test, rather than leaving the tests to wait on it.
    if WaitForSingleObject(started.hProcess, 300_000) == DWORD(WAIT_TIMEOUT) {
        TerminateProcess(started.hProcess, 1)
        Issue.record("rayo didn't end within five minutes")
    }
    var code: DWORD = 0
    try #require(GetExitCodeProcess(started.hProcess, &code), "no exit code: Windows error \(GetLastError())")
    return code
}

extension [String: String] {
    /// This environment, with the variable `name`, in whatever case its name is written, set to `value`.
    func setting(_ name: String, to value: String) -> [String: String] {
        var environment = filter { $0.key.uppercased() != name.uppercased() }
        environment[name] = value
        return environment
    }
}
#else
/// Runs the `rayo` at `executable` with `arguments` in `directory` and `environment`, with its standard input closed,
/// and gives the code it exits with.
func rayoWithoutStandardInput(
    _ arguments: [String], in directory: URL, environment: [String: String], running executable: URL,
) throws -> Int32 {
    // Foundation can't close a standard stream for a process it runs, so a shell closes it and becomes `rayo`.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "exec \"$0\" \"$@\" <&-", executable.path] + arguments
    process.currentDirectoryURL = directory
    process.environment = environment
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}
#endif
