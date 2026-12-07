import Testing
import RayoCheckedProgram
import RayoIR
import RayoOwnership
import RayoSema
import RayoStd
import RayoSyntax

struct PreludeTests {
    // A fault in std's prelude would stop every compile, so each target's prelude passes each check of its own.
    @Test(arguments: [
        Target(platform: .macOS, architecture: .arm64), Target(platform: .linux, architecture: .x86_64),
        Target(platform: .windows, architecture: .x86_64),
    ])
    func `std's prelude passes the checks and the ownership checks for each target rayoc builds for`(
        target: Target,
    ) throws {
        let (prelude, syntaxErrors) = Parser.parse(Std.prelude)
        #expect(syntaxErrors.isEmpty)
        let checked = Checker.check(Parser.parse("func main() {}").file, seeing: try #require(prelude), for: target)
        #expect(checked.preludeDiagnostics.isEmpty)
        #expect(OwnershipChecker.check(Lowering.lower(checked.program)).errors.isEmpty)
    }
}
