import Foundation
import Testing
import RayoDriver
import RayoLLVMInstall
import RayoRuntime
import ToolStandIn

/// The `rayoc` that the tests that run `rayo` in this process compile with.
private let compiler = builtProduct("rayoc")

// A test reads this code from a run of `rayo` in this process, since Foundation, which runs the built `rayo`, reports
// an exception's code without its two highest bits.
#if os(Windows)
/// The exit code of a program that overflows its stack: Windows raises the exception 0xC00000FD on the guard page.
private let stackOverflowExitCode = Int32(bitPattern: 0xC000_00FD)
#else
/// The exit code a shell reports for a program that overflows its stack: the guard page ends it by SIGSEGV.
private let stackOverflowExitCode = 128 + SIGSEGV
#endif

#if os(Windows)
/// An end that Windows reports as an access violation's, 0xC0000005, and how `rayo` describes it. A stand-in can't
/// raise one, but exiting with its code ends the stand-in the same way as Windows reports it.
private let crash = (
    end: ToolStandIn.End.exit(Int32(bitPattern: 0xC000_0005)),
    description: "crashed with exception 0xC0000005",
)
#else
/// An end by a signal, and how `rayo` describes it.
private let crash = (end: ToolStandIn.End.signal(9), description: "was ended by signal 9")
#endif

/// Compiles `source`, saved as `main.rayo` in a directory of its own, in the build mode `options` name, and runs
/// it, with `rayo run` in that directory. A source that can't be saved is recorded as an issue, and gives exit
/// code -1.
func run(_ source: String, options: [String] = []) -> CommandResult {
    do {
        return try withTemporaryDirectory { directory in
            _ = try save(source, as: "main.rayo", in: directory)
            return rayo(["run"] + options + ["main.rayo"], in: directory)
        }
    } catch {
        Issue.record(error)
        return CommandResult(exitCode: -1, output: "", errors: "")
    }
}

/// The output of running `body` as `main`'s body, which must not fail.
func output(_ body: String) -> String {
    let result = run("func main() {\n\(body)\n}")
    #expect(result.exitCode == 0)
    #expect(result.errors == "")
    return result.output
}

/// A run that panicked: the reason it gave, and the output written before it.
struct Panic: Equatable {
    var reason: String
    var output = ""
}

/// The panic `result` reports in `path`, at any line and column; nil unless the error stream is exactly that one
/// panic's line and the exit code is a panic's.
func panic(in result: CommandResult, file path: String = "main.rayo") -> Panic? {
    guard result.exitCode == ProgramRuntime.panicExitCode, result.errors.hasPrefix(path + ":"),
          result.errors.hasSuffix("\n") else { return nil }
    let line = result.errors.dropFirst(path.count + 1).dropLast()
    let fields = line.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
    guard !line.contains("\n"), fields.count == 4, fields[0..<2].allSatisfy(isNumeral), fields[2] == " panic",
          fields[3].hasPrefix(" ") else { return nil }
    return Panic(reason: String(fields[3].dropFirst()), output: result.output)
}

private func isNumeral(_ text: Substring) -> Bool {
    !text.isEmpty && text.allSatisfy { ("0"..."9").contains($0) }
}

/// Runs an empty `main`, linked with `linkTools` in the way `options` name.
private func runEmptyMain(options: [String] = [], linkTools: LinkTools) async throws -> CommandResult {
    try await withTemporaryDirectory { directory in
        let source = try save("func main() {}", as: "main.rayo", in: directory)
        return await Driver.run(["run"] + options + [source], compiler: compiler, linkTools: [linkTools])
    }
}

/// What `executable` writes to its standard output when run with `arguments`, once it exits with 0.
private func runExecutable(_ executable: URL, arguments: [String] = []) throws -> String {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let written = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return written
}

/// The environment these tests run in, with `directory` first on its search path.
private func environment(searchingFirst directory: URL) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    #if os(Windows)
    // Windows reads an environment variable's name in any case, and its own name for the search path is `Path`.
    let name = environment.keys.first { $0.uppercased() == "PATH" } ?? "Path"
    let separator = ";"
    #else
    let name = "PATH"
    let separator = ":"
    #endif
    environment[name] = directory.path + separator + environment[name, default: ""]
    return environment
}

/// The symbols `executable` exports, as the LLVM install's tools list them.
private func symbols(exportedBy executable: URL) throws -> [String] {
    #if os(Windows)
    // An executable's export table lists each symbol it exports by its name.
    return try values(of: "Name", in: executable, listedBy: "--coff-exports")
    #else
    // Each line of the symbol table ends in a symbol's name.
    let arguments = ["--extern-only", "--defined-only", executable.path]
    let listing = try runExecutable(llvmTool("llvm-nm"), arguments: arguments)
    return listing.split(whereSeparator: \.isNewline).compactMap { $0.split(separator: " ").last.map(String.init) }
    #endif
}

/// The values of each `field` that the LLVM install's `llvm-readobj`, given `option`, lists for `executable`.
private func values(of field: String, in executable: URL, listedBy option: String) throws -> [String] {
    // `llvm-readobj` lists each field on a line of its own, indented, as its name, `: ` and its value.
    let listing = try runExecutable(llvmTool("llvm-readobj"), arguments: [option, executable.path])
    return listing.split(whereSeparator: \.isNewline).compactMap { line in
        let entry = line.drop { $0 == " " }
        return entry.hasPrefix(field + ": ") ? String(entry.dropFirst(field.count + 2)) : nil
    }
}

/// The architecture `llvm-readobj` names for the host's executables.
#if arch(arm64)
private let hostArchitecture = "aarch64"
#elseif arch(x86_64)
private let hostArchitecture = "x86_64"
#endif

/// The LLVM install's tool `name`.
private func llvmTool(_ name: String) -> URL {
    URL(fileURLWithPath: LLVMInstall.toolDirectory).appendingPathComponent(Executable.fileName(name))
}

struct BuildTests {
    @Test("build writes an executable beside the source, named after it")
    func build() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() { print(42) }", as: "answer.rayo", in: directory)
            #expect(rayo(["build", "answer.rayo"], in: directory) == CommandResult(exitCode: 0, output: "", errors: ""))

            #expect(try runExecutable(directory.appendingPathComponent(Executable.fileName("answer"))) == "42\n")
        }
    }

    @Test("build needs a name before '.rayo', so the executable can't replace the source", arguments: [
        ("answer", "'answer' doesn't end in '.rayo'"),
        ("dir/.rayo", "'dir/.rayo' has no name before '.rayo'"),
        ("dir/..rayo", "'dir/..rayo' has no name before '.rayo'"),
        ("dir/...rayo", "'dir/...rayo' has no name before '.rayo'"),
    ])
    func nameRequired(path: String, message: String) async {
        // No file exists at the path, so a check that let the path through would fail without writing anything.
        #expect(await Driver.run(["build", path], compiler: compiler) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: \(message)\n"))
    }

    @Test("build and run need the clang of the LLVM install, and a directory named clang isn't one")
    func clangMissing() async throws {
        try await withTemporaryDirectory { directory in
            let decoy = directory.appendingPathComponent("clang")
            try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: true)
            for clang in [directory.appendingPathComponent("nonexistent"), decoy] {
                let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
                #expect(try await runEmptyMain(linkTools: tools) ==
                    CommandResult(exitCode: 1, output: "", errors: "rayo: can't find clang at '\(clang.path)'\n"))
            }
        }
    }

    @Test("a clang that fails has its errors reported")
    func clangFails() async throws {
        try await withTemporaryDirectory { directory in
            let clang = try install(ToolStandIn([.write("clang: something broke\n")], then: .exit(1)),
                                    as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            #expect(try await runEmptyMain(linkTools: tools) ==
                CommandResult(exitCode: 1, output: "", errors: "rayo: clang failed:\nclang: something broke\n"))
        }
    }

    @Test("a clang that fails without writing anything is reported as failed")
    func clangFailsSilently() async throws {
        try await withTemporaryDirectory { directory in
            let clang = try install(ToolStandIn([], then: .exit(1)), as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            #expect(try await runEmptyMain(linkTools: tools) ==
                CommandResult(exitCode: 1, output: "", errors: "rayo: clang failed\n"))
        }
    }

    @Test("a clang that fails has its errors reported with each byte that isn't UTF-8 replaced")
    func clangFailsWithoutUTF8() async throws {
        try await withTemporaryDirectory { directory in
            let written = Array("clang: can't open 'caf".utf8) + [0xE9] + Array("'\n".utf8)
            let clang = try install(ToolStandIn([.writeBytes(written)], then: .exit(1)), as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            #expect(try await runEmptyMain(linkTools: tools) == CommandResult(
                exitCode: 1,
                output: "",
                errors: "rayo: clang failed:\nclang: can't open 'caf\u{FFFD}'\n",
            ))
        }
    }

    @Test("a clang that writes a byte that isn't UTF-8 and succeeds links the program")
    func clangWarnsWithoutUTF8() async throws {
        try await withTemporaryDirectory { directory in
            let standIn = ToolStandIn([.writeBytes([0xE9])], then: .handOff(toToolAt: LinkTools.installed.clang))
            let clang = try install(standIn, as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            let source = try save("func main() { print(42) }", as: "main.rayo", in: directory)
            let result = await Driver.run(["run", source], compiler: compiler, linkTools: [tools])
            #expect(result == CommandResult(exitCode: 0, output: "42\n", errors: ""))
        }
    }

    @Test("a clang that doesn't exit on its own is reported with how it ended", arguments: [
        ("", "rayo: clang \(crash.description)\n"),
        ("clang: started\n", "rayo: clang \(crash.description):\nclang: started\n"),
    ])
    func clangCrashes(written: String, errors: String) async throws {
        try await withTemporaryDirectory { directory in
            let clang = try install(ToolStandIn([.write(written)], then: crash.end), as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            #expect(try await runEmptyMain(linkTools: tools) ==
                CommandResult(exitCode: 1, output: "", errors: errors))
        }
    }

    @Test("rayoc compiles the program itself, and clang only links it")
    func clangOnlyLinks() async throws {
        try await withTemporaryDirectory { directory in
            // Hands what it is given to the installed clang, unless it is source clang would compile.
            let standIn = ToolStandIn([.refuseArguments(endingIn: [".ll", ".bc", ".c", ".s"])],
                                      then: .handOff(toToolAt: LinkTools.installed.clang))
            let clang = try install(standIn, as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
            let source = try save("func main() { print(42) }", as: "main.rayo", in: directory)
            let result = await Driver.run(["run", source], compiler: compiler, linkTools: [tools])
            #expect(result == CommandResult(exitCode: 0, output: "42\n", errors: ""))
        }
    }

    @Test("""
        each linker links an executable for the host's architecture that runs, and LLD links unless the platform's \
        linker is asked for
        """,
          arguments: [(["--linker=lld"], true), (["--linker=platform"], false), ([], true)])
    func linkers(options: [String], linksWithLLD: Bool) async throws {
        try await withTemporaryDirectory { directory in
            // Records that it ran, and hands what it is given to the installed LLD.
            let ran = directory.appendingPathComponent("lld-ran")
            let standIn = ToolStandIn([.touch(ran)], then: .handOff(toToolAt: LinkTools.installed.lld))
            // clang on Windows finds LLD by its name, `lld-link`, in the directory `rayo` names.
            #if os(Windows)
            let lld = try install(standIn, as: "lld-link", in: directory)
            #else
            let lld = try install(standIn, as: "lld", in: directory)
            #endif
            let source = try save("func main() { print(42) }", as: "answer.rayo", in: directory)
            let tools = LinkTools(clang: LinkTools.installed.clang, lld: lld)
            let result = await Driver.run(["build"] + options + [source], compiler: compiler, linkTools: [tools])
            #expect(result == CommandResult(exitCode: 0, output: "", errors: ""))
            let executable = directory.appendingPathComponent(Executable.fileName("answer"))
            #expect(try values(of: "Arch", in: executable, listedBy: "--file-headers") == [hostArchitecture])
            #expect(try runExecutable(executable) == "42\n")
            #expect(FileManager.default.fileExists(atPath: ran.path) == linksWithLLD)
        }
    }

    @Test("linking with LLD needs the LLD of the LLVM install, and the platform's linker doesn't")
    func lldMissing() async throws {
        // The closure throws and awaits only from inside `#expect`, which its type isn't inferred from.
        try await withTemporaryDirectory { directory async throws in
            let lld = directory.appendingPathComponent("nonexistent", isDirectory: true)
                .appendingPathComponent(Executable.fileName("lld"))
            let tools = LinkTools(clang: LinkTools.installed.clang, lld: lld)
            #expect(try await runEmptyMain(linkTools: tools) == CommandResult(exitCode: 1, output: "", errors: """
                rayo: can't find LLD at '\(lld.path)': install LLD 23, run 'swift package purge-cache' and \
                build rayo again, or link with --linker=platform

                """))
            #expect(try await runEmptyMain(options: ["--linker=platform"], linkTools: tools) ==
                CommandResult(exitCode: 0, output: "", errors: ""))
        }
    }

    @Test("the platform's linker is the platform's, not a linker of its name first on the search path")
    func platformLinkerIgnoresSearchPath() async throws {
        try await withTemporaryDirectory { directory in
            #if os(Windows)
            let name = "link"
            #else
            let name = "ld"
            #endif
            let ran = directory.appendingPathComponent("linker-ran")
            _ = try install(ToolStandIn([.touch(ran)], then: .exit(1)), as: name, in: directory)
            let source = try save("func main() { print(42) }", as: "main.rayo", in: directory)
            let result = await Driver.run(["run", "--linker=platform", source], compiler: compiler,
                                          environment: environment(searchingFirst: directory))
            #expect(result == CommandResult(exitCode: 0, output: "42\n", errors: ""))
            #expect(!FileManager.default.fileExists(atPath: ran.path))
        }
    }

    @Test(
        "an executable exports nothing of the program or the runtime, and on macOS and Linux exports the C entry point")
    func exportedSymbols() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "empty.rayo", in: directory)
            #expect(rayo(["build", "empty.rayo"], in: directory) == CommandResult(exitCode: 0, output: "", errors: ""))

            let exported = try symbols(exportedBy: directory.appendingPathComponent(Executable.fileName("empty")))
            #expect(exported.filter { $0.contains("rayo.") } == [])
            #if os(Windows)
            // A Windows executable exports only the functions marked for export, and the C entry point is none.
            #expect(exported == [])
            #else
            #expect(exported.contains { $0 == "main" || $0 == "_main" })
            #endif
        }
    }

    #if os(Windows)
    @Test("on Windows each linker links an executable whose main thread reserves a stack of 16 MiB",
          arguments: [["--linker=lld"], ["--linker=platform"]])
    func stackReserve(options: [String]) throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "empty.rayo", in: directory)
            #expect(rayo(["build"] + options + ["empty.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))

            let executable = directory.appendingPathComponent(Executable.fileName("empty"))
            #expect(try values(of: "SizeOfStackReserve", in: executable, listedBy: "--file-headers") == ["16777216"])
        }
    }
    #endif

    @Test("build builds in the mode it names")
    func buildMode() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() { print(9223372036854775807 + 1) }", as: "overflow.rayo", in: directory)
            #expect(rayo(["build", "--debug", "overflow.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))

            let executable = Process()
            executable.executableURL = directory.appendingPathComponent(Executable.fileName("overflow"))
            let errors = Pipe()
            executable.standardError = errors
            try executable.run()
            executable.waitUntilExit()
            let reported = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let result = CommandResult(exitCode: executable.terminationStatus, output: "", errors: reported)
            #expect(panic(in: result, file: "overflow.rayo") == Panic(reason: "integer overflow"))
        }
    }

    @Test("a run whose output is the terminal's ends with the program's exit status")
    func attached() async throws {
        try await withTemporaryDirectory { directory in
            let source = try save("func main() { print(1 / 0) }", as: "main.rayo", in: directory)
            let result = await Driver.run(["run", source], compiler: compiler, processOutput: .inherited)
            #expect(result == CommandResult(exitCode: ProgramRuntime.panicExitCode, output: "", errors: ""))
        }
    }

    // Windows ends a process by an exception, not a signal.
    #if os(Windows)
    @Test("a run that an exception ends ends with the exception's code")
    func exception() async throws {
        try await withTemporaryDirectory { directory in
            // A recursion with no end overflows the stack, which Windows reports as the exception 0xC00000FD.
            let source = try save("""
                func main() { print(deeper(0)) }
                func deeper(_ n: Int) -> Int { deeper(n + 1) + 1 }
                """, as: "main.rayo", in: directory)
            #expect(await Driver.run(["run", "--debug", source], compiler: compiler) ==
                CommandResult(exitCode: stackOverflowExitCode, output: "", errors: ""))
        }
    }
    #endif

    @Test(.timeLimit(.minutes(1)), arguments: [["--debug"], ["--release"]])
    func `an array larger than the stack ends the run on the stack's guard page`(mode: [String]) async throws {
        // The array takes 32 MB, more than the main thread's stack on any host, and `main` reads every element, so
        // optimising keeps the array in its frame. Unless each page of the frame is touched in turn from the top, the
        // frame can skip past the guard page below the stack, and the program write into whatever lies there.
        let source = """
            func main() {
                let a: [4000000 of Int] = .init(repeating: 1)
                var sum = 0
                var i: UInt = 0
                while i < a.count {
                    sum += a[i]
                    i += 1
                }
                print(sum)
            }
            """
        try await withTemporaryDirectory { directory in
            let path = try save(source, as: "main.rayo", in: directory)
            #expect(await Driver.run(["run"] + mode + [path], compiler: compiler) ==
                CommandResult(exitCode: stackOverflowExitCode, output: "", errors: ""))
        }
    }

    @Test("build and run take a source whose path has spaces, and build writes the executable beside it")
    func pathWithSpaces() throws {
        try withTemporaryDirectory { directory in
            let folder = directory.appendingPathComponent("a folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try save("func main() { print(42) }", as: "the answer.rayo", in: folder)
            #expect(rayo(["run", "a folder/the answer.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "42\n", errors: ""))

            #expect(rayo(["build", "a folder/the answer.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))
            #expect(try runExecutable(folder.appendingPathComponent(Executable.fileName("the answer"))) == "42\n")
        }
    }
}

struct IntegerTests {
    @Test func `the output a program printed before it panics comes out before the panic`() {
        let source = "func main() {\n    print(1)\n    print(9223372036854775807 + 1)\n}"
        #expect(panic(in: run(source, options: ["--debug"])) == Panic(reason: "integer overflow", output: "1\n"))
    }

    @Test func `a build that names no mode is a release build, where overflow wraps`() {
        #expect(run("func main() { print(9223372036854775807 + 1) }") ==
            CommandResult(exitCode: 0, output: "-9223372036854775808\n", errors: ""))
    }
}
