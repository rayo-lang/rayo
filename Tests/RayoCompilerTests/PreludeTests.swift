import Testing
@testable import RayoCompiler
import RayoDiagnostics
import RayoSema

/// Calling each overload of `print` reaches every function in the prelude.
private let callsEachPrint = Array("""
    func main() {
        let count: UInt = 2
        print(1)
        print(count)
        print(true)
    }
    """.utf8)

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
        let checked = try Compiler.parse([callsEachPrint])
            .check(for: target)
            .value(reporting: &errors)
        let compiled = try Compiler.parse([callsEachPrint])
            .validate(for: target)
            .value(reporting: &errors)
        #expect(errors.isEmpty)

        // Checking drops each function of the prelude that the module doesn't reach, so the program reaches each body
        // of the prelude, and no stage after checking finds one failed.
        let checkedBodies = Set(checked.bodies.keys)
        #expect(Set(compiled.ir.bodies.keys) == checkedBodies)
    }
}
