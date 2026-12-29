import Foundation
import Testing

/// Exercises argument parsing and file handling through the installed command interfaces.
struct RayocTests {
    @Test(arguments: [
        ["--check", "--parse", "a.rayo"],
        ["--check", "--check", "a.rayo"],
        ["--check", "--debug", "a.rayo"],
        ["--check", "--fast", "a.rayo"],
        ["--emit=ir", "--emit=checked", "a.rayo"],
        ["-o", "a.o", "-o", "b.o", "a.rayo"],
        ["-o", "a.o", "--debug", "--debug", "a.rayo"],
        ["-o", "a.o", "--debug", "--release", "a.rayo"],
        ["-o", "", "a.rayo"],
        ["-o=", "a.rayo"],
        ["-o"],
        ["--check", "--library", "--library", "a.rayo"],
        ["--check", "--module-name", "a", "--module-name", "a", "a.rayo"],
        ["--check", "--module-name", "", "a.rayo"],
    ])
    func `invalid options report a usage error`(_ arguments: borrowing [String]) throws {
        try withTemporaryDirectory { directory in
            let result = rayo(copy arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 2)
            #expect(!result.errors.isEmpty)
        }
    }

    @Test(arguments: [
        ("--libary", ["--libary", "--check", "a.rayo"]),
        ("--libary", ["--check", "--libary", "a.rayo"]),
        ("--libary", ["--check", "a.rayo", "--libary"]),
        ("-check", ["-check", "a.rayo"]),
        ("-check", ["--check", "a.rayo", "-check"]),
    ])
    func `a mistyped option is reported as an option wherever it stands`(option: String, arguments: [String]) throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "a.rayo", in: directory)
            let result = rayo(arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 2)
            #expect(result.errors.hasPrefix("Error: Unknown option '\(option)'"), "\(result)")
        }
    }

    @Test(arguments: [
        (["--check", "--module-name", "a", "--module-name", "b", "a.rayo"], "Got two module names, 'a' and 'b'."),
        (["-o", "a.o", "--debug", "--release", "a.rayo"], "Got two build modes, 'debug' and 'release'."),
        (["--parse", "--check", "a.rayo"], "Got two operations, 'parse' and 'check'."),
        (["a.rayo"], "Choose exactly one of the operations that the help lists."),
        (["--check", "--debug", "a.rayo"], "A build mode applies only where object code is written."),
    ])
    func `a usage error says what is wrong`(arguments: [String], message: String) throws {
        try withTemporaryDirectory { directory in
            let result = rayo(arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 2)
            #expect(result.errors.hasPrefix("Error: \(message)"), "\(result.errors)")
        }
    }

    @Test(arguments: ["for", "Self", "task", "std", "été", "x²", "2d", "a b", "a//b", "a.b", "`init`", "`of`"])
    func `a module name that isn't an identifier, or is std's, is a usage error`(name: String) throws {
        try withTemporaryDirectory { directory in
            // The module compiles under another name, so that only this one can stop it.
            _ = try save("func main() {}", as: "a.rayo", in: directory)
            let arguments = ["--check", "--module-name", name, "a.rayo"]
            let result = rayo(arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 2)
            #expect(result.errors.hasPrefix("Error: '\(name)' can't name a module."), "\(result.errors)")
        }
    }

    @Test(arguments: ["games", "_games2", "of", "Std"])
    func `a module takes any identifier for its name, a contextual keyword among them`(name: String) throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "a.rayo", in: directory)
            let arguments = ["--check", "--module-name", name, "a.rayo"]
            let result = rayo(arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result == CommandResult(exitCode: 0, output: "", errors: ""))
        }
    }

    @Test(arguments: ["-h", "--help"])
    func `both commands show their help for each of its names`(name: String) throws {
        try withTemporaryDirectory { directory in
            let compiler = rayo(["--check", name], in: directory, running: builtProduct("rayoc"))
            #expect(compiler.exitCode == 0)
            #expect(compiler.output.contains("\n  -h, --help "))
            for arguments in [[name], ["check", name]] {
                let driver = rayo(arguments, in: directory)
                #expect(driver.exitCode == 0)
                #expect(driver.output.contains("\n  -h, --help "))
            }
        }
    }

    @Test func `both commands print the version that the toolchain is built as`() throws {
        // The version is the one the source tree names.
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let versionFile = tests.appendingPathComponent("../../Sources/RayoCLI/VERSION")
        let version = try String(contentsOf: versionFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Neither command needs a file or another option to say it.
        try withTemporaryDirectory { directory in
            let compiler = rayo(["--version"], in: directory, running: builtProduct("rayoc"))
            #expect(compiler == CommandResult(exitCode: 0, output: "rayoc \(version)\n", errors: ""))
            let driver = rayo(["--version"], in: directory)
            #expect(driver == CommandResult(exitCode: 0, output: "rayo \(version)\n", errors: ""))
        }
    }

    @Test(arguments: ["-foo.rayo", "-hello.rayo", "--check"])
    func `both commands take a source name that starts with a dash only after '--'`(name: String) throws {
        try withTemporaryDirectory { directory in
            // After `--`, both commands check the file.
            _ = try save("func main() {}", as: name, in: directory)
            let compiler = builtProduct("rayoc")
            #expect(rayo(["--check", "--", name], in: directory, running: compiler).exitCode == 0)
            #expect(rayo(["check", "--", name], in: directory).exitCode == 0)

            // Without it, both take the name for an option.
            #expect(rayo(["--check", name], in: directory, running: compiler).exitCode == 2)
            #expect(rayo(["check", name], in: directory).exitCode == 2)
        }
    }

    @Test func `a '-h' after '--' is a source name, and asks for no help`() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "-h", in: directory)
            let checked = CommandResult(exitCode: 0, output: "", errors: "")
            #expect(rayo(["--check", "--", "-h"], in: directory, running: builtProduct("rayoc")) == checked)
            #expect(rayo(["check", "--", "-h"], in: directory) == checked)
        }
    }

    @Test(arguments: ["--name", "--debug", "-o", "-h", "--help"])
    func `the word after '-o' is the output path, whatever it starts with`(name: String) throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "a.rayo", in: directory)
            let result = rayo(["-o", name, "a.rayo"], in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 0, "\(result.errors)")
            #expect(try !Data(contentsOf: directory.appendingPathComponent(name)).isEmpty)
        }
    }

    @Test func `help lists each option, and shows none as one to repeat`() throws {
        try withTemporaryDirectory { directory in
            // Every option has its place in the list, with the values and the default it has.
            let result = rayo(["--help"], in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 0)
            for option in ["--parse", "--check", "--emit", "-o", "--debug", "--release", "--library", "--module-name"] {
                #expect(result.output.contains("\n  \(option) "))
            }
            #expect(result.output.contains("OPERATIONS:\n  --parse "))
            #expect(result.output.contains("checked, ir"))
            #expect(result.output.contains("default: main"))

            // Only the source files may be several.
            let usage = result.output.split(separator: "\n").filter { $0.hasPrefix("USAGE:") }
            #expect(usage == ["USAGE: rayoc [<options>] [--] <file> ..."])
        }
    }

    @Test func `a named library can dump IR and write an object from two source files`() throws {
        try withTemporaryDirectory { directory in
            // A library can use main as a regular function with a parameter.
            try Data("func main(_ n: Int) -> Int { score() + n }".utf8)
                .write(to: directory.appendingPathComponent("a.rayo"))
            try Data("func score() -> Int { 42 }".utf8).write(to: directory.appendingPathComponent("b.rayo"))
            let inputs = ["--library", "--module-name", "games", "a.rayo", "b.rayo"]

            // Check that the requested module name reaches the IR.
            let compiler = builtProduct("rayoc")
            let dump = rayo(["--emit=ir"] + inputs, in: directory, running: compiler)
            #expect(dump.exitCode == 0)
            #expect(dump.output.contains("games"))

            // The output path can also begin with a dash.
            let built = rayo(["-o", "-games.o"] + inputs, in: directory, running: compiler)
            #expect(built.exitCode == 0)
            let bytes = try Data(contentsOf: directory.appendingPathComponent("-games.o"))
            #expect(!bytes.isEmpty)
        }
    }

    @Test(arguments: ["score.rayo", "./score.rayo", "folder/../score.rayo"])
    func `an output path that leads to a source file is an error, however it is spelled`(output: String) throws {
        try withTemporaryDirectory { directory in
            let folder = directory.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try expectRefusal(ofOutput: output, in: directory)
        }
    }

    @Test func `an absolute output path that leads to a source file is an error`() throws {
        try withTemporaryDirectory { directory in
            try expectRefusal(ofOutput: directory.appendingPathComponent("score.rayo").path, in: directory)
        }
    }

    @Test func `an output that is a hard link to a source file is an error`() throws {
        try withTemporaryDirectory { directory in
            try expectRefusal(ofOutput: "score.o", in: directory) { source in
                try FileManager.default.linkItem(at: source, to: directory.appendingPathComponent("score.o"))
            }
        }
    }

    #if !os(Windows)
    // Windows makes symbolic links only for administrators and in developer mode.
    @Test func `an output that is a symbolic link to a source file is an error`() throws {
        try withTemporaryDirectory { directory in
            try expectRefusal(ofOutput: "score.o", in: directory) { source in
                let link = directory.appendingPathComponent("score.o")
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
            }
        }
    }
    #endif

    @Test func `an object file from an earlier build is replaced`() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() {}", as: "a.rayo", in: directory)
            let earlier = "from an earlier build"
            _ = try save(earlier, as: "a.o", in: directory)

            let built = rayo(["-o", "a.o", "a.rayo"], in: directory, running: builtProduct("rayoc"))
            #expect(built == CommandResult(exitCode: 0, output: "", errors: ""))
            #expect(try Data(contentsOf: directory.appendingPathComponent("a.o")) != Data(earlier.utf8))
        }
    }
}

/// Expects `rayoc` to refuse to write object code to `output`, which leads to the second of two source files in
/// `directory`, `score.rayo`, and to leave that file as it was. `link` may first link another path to it.
private func expectRefusal(
    ofOutput output: borrowing String,
    in directory: borrowing URL,
    linking link: borrowing (URL) throws -> Void = { _ in },
) throws {
    // Save a module that compiles, so that only the output path can stop it.
    let source = "func score() -> Int { 42 }"
    _ = try save("func main() { print(score()) }", as: "main.rayo", in: directory)
    let file = URL(fileURLWithPath: try save(source, as: "score.rayo", in: directory))
    try link(file)

    // The error names the output and the source as the command line spells them.
    let arguments = ["-o", copy output, "main.rayo", "score.rayo"]
    let result = rayo(arguments, in: copy directory, running: builtProduct("rayoc"))
    let message = "rayoc: can't write '\(copy output)' over the source file 'score.rayo'\n"
    #expect(result == CommandResult(exitCode: 1, output: "", errors: message))
    #expect(try String(contentsOf: file, encoding: .utf8) == source)
}
