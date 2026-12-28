@testable import RayoLLVM
import Testing

struct `Programs of branches, loops, moves and assignments` {
    @Test(arguments: 0..<UInt64(24)) func `destroy each value they make once`(seed: UInt64) throws {
        let source = GeneratedProgram.source(seed: seed)
        for build in [Build.debug, .release] {
            let result = try run(source, in: build)
            #expect(result.panic == nil, "\(source)")

            // The program prints only how many values it made.
            #expect(result.printed.split(separator: "\n").count == 1, "\(source)")
        }
    }
}
