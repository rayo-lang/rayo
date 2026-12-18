import Testing
@testable import RayoCompiler
import RayoDiagnostics
import RayoSema

/// Reads every path as a file whose `main` calls each `print` of std's prelude, which between them reach every
/// function in it.
private func callsEachPrint(_ path: String) -> [UInt8]? {
    Array("""
        func main() {
            let count: UInt = 2
            print(1)
            print(count)
            print(true)
        }
        """.utf8)
}

struct PreludeTests {
    // A fault in std's prelude would stop every compile, so it passes each stage of the front end for each target.
    @Test(arguments: [
        Target(platform: .macOS, architecture: .arm64), Target(platform: .linux, architecture: .x86_64),
        Target(platform: .windows, architecture: .x86_64),
    ])
    func `every body of std's prelude passes each stage of the front end for each target rayoc builds for`(
        target: Target,
    ) throws {
        var errors: [Diagnostic] = []
        let checked = try Compiler.parse("main.rayo", readFile: callsEachPrint)
            .checkSemantics(for: target)
            .accepted(reporting: &errors)
        let compiled = try Compiler.parse("main.rayo", readFile: callsEachPrint)
            .frontEnd(for: target)
            .accepted(reporting: &errors)
        #expect(errors.isEmpty)

        // Checking drops each function `main` doesn't reach, so the program reaches each body of the prelude, and no
        // stage after checking finds one failed.
        let checkedBodies = Set(checked.program.bodies.keys)
        #expect(Set(compiled.program.bodies.keys) == checkedBodies)
    }
}
