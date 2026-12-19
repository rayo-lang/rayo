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
        ["-o", "--debug", "a.rayo"],
        ["-o", "a.o", "-o", "b.o", "a.rayo"],
        ["--check", "--module-name=", "a.rayo"],
    ])
    func `invalid options report a usage error`(_ arguments: borrowing [String]) throws {
        try withTemporaryDirectory { directory in
            let result = rayo(copy arguments, in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 2)
            #expect(!result.errors.isEmpty)
        }
    }

    @Test func `both commands accept a source name starting with a dash`() throws {
        try withTemporaryDirectory { directory in
            // Run both commands in the directory containing the relative path.
            try Data("func main() {}".utf8).write(to: directory.appendingPathComponent("-foo.rayo"))
            let compiler = rayo(["--check", "-foo.rayo"], in: directory, running: builtProduct("rayoc"))
            let driver = rayo(["check", "-foo.rayo"], in: directory)

            // Both commands must reach the checker.
            #expect(compiler.exitCode == 0)
            #expect(driver.exitCode == 0)
        }
    }

    @Test func `a terminator allows an option spelling as a filename`() throws {
        try withTemporaryDirectory { directory in
            try Data("func main() {}".utf8).write(to: directory.appendingPathComponent("--check"))
            let result = rayo(["--check", "--", "--check"], in: directory, running: builtProduct("rayoc"))
            #expect(result.exitCode == 0)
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
}
