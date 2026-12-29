import RayoCompiler
import RayoDiagnostics
import Testing

private let objectFile = CompilerInvocation.Output.objectFile(path: "a.o", build: .release)

/// What `rayoc` gives for `source`, saved as `a.rayo`, where it is asked for `output`, and whether it wrote `a.o`.
private func compiled(_ source: String, to output: CompilerInvocation.Output) -> (result: CompilerResult, wrote: Bool) {
    var files = InMemoryFileSystem(["a.rayo": Array(source.utf8)])
    let result = Compiler.run(CompilerInvocation(path: "a.rayo", output: output), files: &files)
    return (result, files.written["a.o"] != nil)
}

struct UnreadParameterTests {
    @Test(arguments: [(CompilerInvocation.Output.check, false), (objectFile, true)])
    func `a parameter that no code reads is a warning, and the module compiles`(
        output: CompilerInvocation.Output, writes: Bool,
    ) {
        let (result, wrote) = compiled("func main() { f(1) }\nfunc f(_ x: Int) { }", to: output)
        #expect(result.exitCode == 0)
        #expect(result.errors == """
            a.rayo:2:10: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it

            """)
        #expect(wrote == writes)
    }

    // The error is in another function, in the warning's own, or found by the stage before the one that warns.
    @Test(arguments: [
        ("func g() {\n    let y = 1\n}\nfunc f(_ x: Int) { }", """
            a.rayo:3:9: error[E0308]: the value assigned to 'y' is never read
            a.rayo:5:10: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it

            """),
        ("func f(_ x: Int) {\n    let y = 1\n}", """
            a.rayo:2:10: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it
            a.rayo:3:9: error[E0308]: the value assigned to 'y' is never read

            """),
        ("func f(_ x: Int) { }\nfunc g() {\n    let y: Bool = 1\n}", """
            a.rayo:2:10: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it
            a.rayo:4:19: error[E0213]: expected Bool, found Int

            """),
    ])
    func `a module with an error beside the warning shows both in source order, and writes nothing`(
        functions: String, shown: String,
    ) {
        let (result, wrote) = compiled("func main() { f(1) }\n" + functions, to: objectFile)
        #expect(result.exitCode == 1)
        #expect(result.errors == shown)
        #expect(!wrote)
    }

    // The body assigns over the argument, so no code reads that either.
    @Test func `a value assigned to a parameter in the body, which no code reads, is an error`() {
        #expect(diagnostics("func main() { f(1) }\nfunc f(_ x: Int) {\n    x = 2\n}").map(\.description) == [
            "2:10: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it",
            "3:5: error[E0308]: the value assigned to 'x' is never read",
        ])
    }
}
