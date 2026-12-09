@testable import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR whose accesses don't end once on every path from where each begins, and what the verifier says is wrong with it
/// once the ownership stage has written their ends.
struct UnscopedAccess: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// The blocks of `main`, built from the statements that lend `x`.
    let blocks: @Sendable (LendingMain) -> [BasicBlock]
    let message: String
}

@Suite("Verifying where each access ends")
struct AccessScopeTests {
    @Test(arguments: unscopedAccesses)
    func `is a violation that names the access and the block`(access: UnscopedAccess) throws {
        let main = try LendingMain()
        let program = try main.running(access.blocks(main))
        let violation = IRViolation(function: "main.main()", message: access.message)
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
    }

    @Test func `an access that ends once on every path from its beginning is no violation`() throws {
        // The access that `view` depends on begins before the branch, and the test ends it after its last use on
        // each path, in `bb1` and `bb2`, as the ownership stage does.
        var program = try lowered("""
            func main() {
                let x = 1
                ref let view = &x
                if x > 0 { _ = view } else { _ = view }
            }
            """)
        try program.changeBody(of: "main.main()") { body in
            body.blocks[1].statements.append(.end(AccessID(index: 0)))
            body.blocks[2].statements.append(.end(AccessID(index: 0)))
        }
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
    }

    @Test func `an access begun again while it is held is a violation`() throws {
        let main = try LendingMain()
        let program = try main.running([block(main.begin(0), main.begin(0), main.end(0), then: .return(nil))])
        let message = "the IR begins a0 at bb0, where it is already held"
        #expect(IRVerifier.verify(program, from: .ownership) == IRViolation(function: "main.main()", message: message))
    }

    @Test func `an access still held where a block ends in 'unreachable' is a violation`() throws {
        let main = try LendingMain()
        let program = try main.running([block(main.begin(0), then: .unreachable)])
        let body = try program.body(of: "main.main()")

        // The whole verifier reports a reached `unreachable` first, so the check of the accesses runs alone.
        let violation = #expect(throws: IRViolation.self) {
            try AccessScopeVerifier(body: body, of: "main()").verify()
        }
        #expect(violation?.message == "the IR leaves the function at bb0 without ending a0")
    }

    @Test func `lowering's IR, whose ends the ownership stage writes later, ends no access`() throws {
        let program = try lowered("func show(_ n: &Int) {}\nfunc main() {\n    let x = 1\n    show(x)\n}")
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `a block that no path reaches is no violation, whatever its accesses`() throws {
        // The test ends the first access, which a path reaches, and leaves the one after the `return` unended.
        var program = try lowered(lendingAfterAReturn)
        try program.changeBody(of: "main.main()") { body in
            try body.insert([.end(AccessID(index: 0))], afterTheCallLent: AccessID(index: 0))
        }
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
    }
}

private let unscopedAccesses = [
    UnscopedAccess(
        testDescription: "an access not ended before the function returns",
        blocks: { main in [block(main.begin(0), main.lend(0), then: .return(nil))] },
        message: "the IR leaves the function at bb0 without ending a0",
    ),
    UnscopedAccess(
        testDescription: "an access ended on one path but not on the other",
        blocks: { main in
            [
                block(main.begin(0), then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.end(0), then: .return(nil)),
                block(then: .return(nil)),
            ]
        },
        message: "the IR leaves the function at bb2 without ending a0",
    ),
    UnscopedAccess(
        testDescription: "an access ended twice on a path",
        blocks: { main in [block(main.begin(0), main.end(0), main.end(0), then: .return(nil))] },
        message: "the IR ends a0 at bb0, where it isn't held",
    ),
    UnscopedAccess(
        testDescription: "an access ended on a path that never began it",
        blocks: { main in
            [
                block(then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.begin(0), main.end(0), then: .return(nil)),
                block(main.end(0), then: .return(nil)),
            ]
        },
        message: "the IR ends a0 at bb2, where it isn't held",
    ),
    UnscopedAccess(
        testDescription: "an access passed to a call after its end",
        blocks: { main in [block(main.begin(0), main.end(0), main.lend(0), then: .return(nil))] },
        message: "the IR uses a0 at bb0, where it isn't held",
    ),
    UnscopedAccess(
        testDescription: "a value made to depend on an access after its end",
        blocks: { main in [block(main.begin(0), main.end(0), main.depend(on: 0), then: .return(nil))] },
        message: "the IR uses a0 at bb0, where it isn't held",
    ),
    UnscopedAccess(
        testDescription: "a block entered holding an access on one path and not on another",
        blocks: { main in
            [
                block(main.begin(0), then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.end(0), then: .goto(.bb(3))),
                block(then: .goto(.bb(3))),
                block(then: .return(nil)),
            ]
        },
        message: "the IR enters bb3 holding a0 on one path and not on another",
    ),
    UnscopedAccess(
        testDescription: "a loop that begins an access on each pass and never ends it",
        blocks: { main in
            [
                block(then: .goto(.bb(1))),
                block(main.begin(0), then: .goto(.bb(1))),
            ]
        },
        message: "the IR enters bb1 holding a0 on one path and not on another",
    ),
]
