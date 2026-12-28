import RayoCompiler
import RayoDiagnostics
import Testing

struct `A 'deinit' in a type's body` {
    @Test(arguments: [
        "struct Torch(let id: Int) { deinit { print(id) } }",
        "enum Torch { case lit\ndeinit {} }",
    ])
    func `isn't supported, whether or not the program makes a value of the type`(type: String) {
        var files = InMemoryFileSystem(["a.rayo": Array("func main() {}\n\(type)".utf8)])
        let result = Compiler.run(CompilerInvocation(path: "a.rayo", output: .check), files: &files)
        #expect(result.exitCode == 1)
        #expect(result.diagnostics.map(\.code) == [.unsupportedMember])
    }

    @Test func `is refused beside the errors in the rest of the program, in the order of the source`() {
        let source = "struct Torch {\n    deinit {}\n}\nfunc main() { lost() }"
        var files = InMemoryFileSystem(["a.rayo": Array(source.utf8)])
        let result = Compiler.run(CompilerInvocation(path: "a.rayo", output: .check), files: &files)
        #expect(result.errors.split(separator: "\n").filter { $0.contains("error[") } == [
            "a.rayo:2:5: error[E0275]: declarations in a type's body aren't supported",
            "a.rayo:4:15: error[E0206]: 'lost' isn't declared",
        ])
    }
}
