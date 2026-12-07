import Testing
@testable import RayoDiagnostics
@testable import RayoCompiler
import RayoIR
import RayoSema
import RayoSource

/// An error at `line` of the file.
private func error(on line: Int) -> Diagnostic {
    let start = SourceLocation(line: line, column: 1, offset: line * 10)
    return Diagnostic(.noMain, at: SourceRange(start, start))
}

/// A warning at `line` of the file. No code is a warning, so it takes an error's code.
private func warning(on line: Int) -> Diagnostic {
    let start = SourceLocation(line: line, column: 1, offset: line * 10)
    return Diagnostic(.noMain, severity: .warning, at: SourceRange(start, start))
}

/// Reads every path as a file that holds an empty `main`.
private func emptyMain(_ path: String) -> [UInt8]? {
    Array("func main() {}".utf8)
}

/// What `rayoc --check` gives for `a.rayo`, a file whose `main` calls `f`, checked for `target` beside `prelude` in
/// place of std's.
private func compiledCallingF(beside prelude: String, for target: Target) -> CompilerResult {
    let callsF: (String) -> [UInt8]? = { _ in Array("func main() {\n    f()\n}".utf8) }
    return Compiler.result(compiling: "a.rayo") { errors throws(CompilationError) in
        let program = try Compiler.frontEnd("a.rayo", readFile: callsF, prelude: Array(prelude.utf8), for: target,
                                            errors: &errors)
        _ = try Compiler.accepted(program, errors: errors)
        return ""
    }
}

struct PipelineTests {
    @Test func `accepting a stage's result gives it on when the program has no errors`() throws {
        #expect(try Compiler.accepted(">", errors: []) == ">")
    }

    @Test func `accepting a stage's result ends the compile with every error gathered, in source order`() {
        let errors = [error(on: 3), error(on: 1), error(on: 2)]
        let gathered = [error(on: 1), error(on: 2), error(on: 3)]
        #expect(throws: CompilationError.rejected(gathered)) {
            try Compiler.accepted(">", errors: errors)
        }
    }

    @Test func `accepting a stage's result gives it on past warnings`() throws {
        #expect(try Compiler.accepted(">", errors: [warning(on: 1)]) == ">")
    }

    @Test func `a stage that gives nothing ends the compile with the errors gathered`() {
        let nothing: String? = nil
        #expect(throws: CompilationError.rejected([error(on: 1)])) {
            try Compiler.accepted(nothing, errors: [error(on: 1)])
        }
    }

    @Test func `a warning is shown as one, and doesn't fail the compile`() {
        let result = Compiler.result(compiling: "a.rayo") { errors throws(CompilationError) in
            let program = try Compiler.frontEnd("a.rayo", readFile: emptyMain, errors: &errors)
            errors.append(warning(on: 1))
            _ = try Compiler.accepted(program, errors: errors)
            return ""
        }
        #expect(result.exitCode == 0)
        #expect(result.diagnostics == [warning(on: 1)])
        #expect(result.errors == """
            a.rayo:1:1: warning[E0201]: the file has no 'main' function, so it can't be built into an \
            executable or run

            """)
    }

    @Test func `the warnings found before rayoc can't go on are shown before why`() {
        let result = Compiler.result(compiling: "a.rayo") { errors throws(CompilationError) in
            errors.append(warning(on: 2))
            try Compiler.write([], to: "a.o") { _, _ in false }
            return ""
        }
        #expect(result.exitCode == 1)
        #expect(result.errors.hasPrefix("a.rayo:2:1: warning[E0201]: "))
        #expect(result.errors.hasSuffix("\nrayoc: can't write 'a.o'\n"))
    }

    // A function of the prelude that `main` doesn't call is dropped before the stages after checking, so the
    // program calls `f`.
    @Test(arguments: [
        // The prelude's `f` fails to declare, so the program's call of it names nothing.
        ("func f() {", """
            a.rayo:2:5: error[E0206]: 'f' isn't declared
            std/prelude.rayo:1:11: error[E0111]: expected '}' to close the block, found the end of the file

            """),
        ("func f() {\n    let flag: Bool = 1\n}", "std/prelude.rayo:2:22: error[E0213]: expected Bool, found Int\n"),
        ("func f() {\n    var x = 1\n    x = 2\n}", """
            std/prelude.rayo:2:9: error[E0308]: the value assigned to 'x' is never read
            std/prelude.rayo:3:5: error[E0308]: the value assigned to 'x' is never read

            """),
    ])
    func `a fault in std's prelude is reported as the program's are, at its place in std's source`(
        prelude: String, shown: String,
    ) {
        let result = compiledCallingF(beside: prelude, for: .host)
        #expect(result.exitCode == 1)
        #expect(result.errors == shown)
    }

    @Test(arguments: [
        ("let flag: Bool = 1", "std/prelude.rayo:3:26: error[E0213]: expected Bool, found Int\n"),
        ("var x = 1\n        x = 2", """
            std/prelude.rayo:3:13: error[E0308]: the value assigned to 'x' is never read
            std/prelude.rayo:4:9: error[E0308]: the value assigned to 'x' is never read

            """),
    ])
    func `a fault in a branch of the prelude that only another target takes fails that target's compile alone`(
        fault: String, shown: String,
    ) throws {
        let host = Target.host
        let otherPlatform = try #require(Target.Platform.allCases.first { $0 != host.platform })
        let prelude = """
            static if target.platform == .\(otherPlatform.rawValue) {
                func f() {
                    \(fault)
                }
            } else {
                func f() {}
            }
            """
        #expect(compiledCallingF(beside: prelude, for: host).errors == "")

        let other = Target(platform: otherPlatform, architecture: host.architecture)
        #expect(compiledCallingF(beside: prelude, for: other).errors == shown)
    }

    @Test func `a function main doesn't reach reports its semantic errors, and none of its ownership errors`() {
        let source = """
            func main() {}
            func f(x: &Int) {
                let y = consume x
                print(y)
            }
            func g() {
                let flag: Bool = 1
            }
            """
        #expect(errors(source) == [.typeMismatch(expected: "Bool", found: "Int")])
    }

    @Test func `a file that can't be read stops the compile with why`() {
        var errors: [Diagnostic] = []
        #expect(throws: CompilationError.failed("can't read 'a.rayo'")) {
            try Compiler.frontEnd("a.rayo", readFile: { _ in nil }, errors: &errors)
        }
    }
}
