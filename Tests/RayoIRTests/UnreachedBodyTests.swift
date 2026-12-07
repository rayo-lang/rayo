import RayoCheckedProgram
import RayoIR
import Testing

struct UnreachedBodyTests {
    @Test func `std's functions no call reaches from the program's own lose their bodies, and the rest keep theirs`()
        throws {
        // `main.unused` is never called, but is the program's own, so it keeps its body and so does `std.f`, which it
        // calls. `std.g` is reached through `std.f`, and `std.h` is reached by no call.
        let program = try IRParser.program(from: """
            main "main.main()"

            func "main.main()"() -> Void {
            bb0:
              return
            }

            func "main.unused()"() -> Void {
            bb0:
              _ = call "std.f()"() @1:1-1:2
              return
            }

            func "std.f()"() -> Void {
            bb0:
              _ = call "std.g()"() @1:1-1:2
              return
            }

            func "std.g()"() -> Void {
            bb0:
              return
            }

            func "std.h()"() -> Void {
            bb0:
              _ = call "std.g()"() @1:1-1:2
              return
            }

            """)

        let reached = program.withoutUnreachedBodies(of: .std)
        let names = reached.definedFunctions.map { reached.functions[$0.id].qualifiedName }
        #expect(names == ["main.main()", "main.unused()", "std.f()", "std.g()"])
        #expect(reached.functions == program.functions)
    }
}
