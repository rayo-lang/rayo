import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR that needs an access before its beginning, in the order of the blocks or on some path, and what the verifier of
/// the rules the emitter trusts says is wrong with it.
struct UnbegunAccess: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// The blocks of `main`, built from the statements that lend `x`.
    let blocks: @Sendable (LendingMain) -> [BasicBlock]
    let message: String
}

@Suite("Verifying that each access begins before its uses")
struct AccessBeginningTests {
    @Test(arguments: accessesUsedInAnEarlierBlock)
    func `a use in a block before the one that begins the access is a violation, whatever the paths`(
        access: UnbegunAccess,
    ) throws {
        let main = try LendingMain()
        let program = try main.running(access.blocks(main))
        let violation = IRViolation(function: "main.main()", message: access.message)
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
        #expect(IRVerifier.verifyEmitterRules(program) == violation)
    }

    @Test(arguments: accessesSomePathHasNotBegun)
    func `a use that a path reaches without beginning the access is a violation`(access: UnbegunAccess) throws {
        let main = try LendingMain()
        let program = try main.running(access.blocks(main))
        #expect(IRVerifier.verifyEmitterRules(program) == IRViolation(function: "main.main()", message: access.message))
    }

    @Test func `an access that a second statement begins is a violation`() throws {
        let main = try LendingMain()
        let program = try main.running([
            block(then: .eitherWay(to: .bb(1), or: .bb(2))),
            block(main.begin(0), main.end(0), then: .goto(.bb(3))),
            block(main.begin(0), main.end(0), then: .goto(.bb(3))),
            block(then: .return(nil)),
        ])
        let violation = IRViolation(
            function: "main.main()", message: "the IR begins a0 at bb2, after another statement that begins it",
        )
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
        #expect(IRVerifier.verifyEmitterRules(program) == violation)
    }

    @Test func `an access that begins on each pass of a loop, before its use, is no violation`() throws {
        // Lowering begins the access on each pass, and the test ends it after its use, as the ownership stage does.
        var program = try lowered("""
            func show(_ n: &Int) {}
            func main() {
                let x = 1
                var i = 0
                while i < 3 {
                    show(x)
                    i += 1
                }
            }
            """)
        let access = AccessID(index: 0)
        try program.changeBody(of: "main.main()") { try $0.insert([.end(access)], afterTheCallLent: access) }
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }

    @Test func `a use in a later block that every path reaches through the beginning is no violation`() throws {
        // Lowering begins a call's accesses just before the call, and a `ref let`'s just before its dependence, so
        // no source uses an access in a later block than its beginning.
        let main = try LendingMain()
        let program = try main.running([
            block(main.begin(0), then: .eitherWay(to: .bb(1), or: .bb(2))),
            block(then: .goto(.bb(2))),
            block(main.lend(0), main.end(0), then: .return(nil)),
        ])
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }

    @Test func `a use after the access ends is no violation of the rules the emitter trusts`() throws {
        // The ownership stage ends an access only after its last use, so no source gives a use after its end.
        let main = try LendingMain()
        let program = try main.running([block(main.begin(0), main.end(0), main.lend(0), then: .return(nil))])
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }
}

/// Bodies that begin an access in a block after one that uses it. Every path to the use begins the access first,
/// except in the block that no path reaches.
private let accessesUsedInAnEarlierBlock = [
    UnbegunAccess(
        testDescription: "an access passed to a call in a block before the one that begins it",
        blocks: { main in
            [
                block(then: .goto(.bb(2))),
                block(main.lend(0), main.end(0), then: .return(nil)),
                block(main.begin(0), then: .goto(.bb(1))),
            ]
        },
        message: "the IR uses a0 at bb1, before its beginning in the order of the blocks",
    ),
    UnbegunAccess(
        testDescription: "a value made to depend on an access in a block before the one that begins it",
        blocks: { main in
            [
                block(then: .goto(.bb(2))),
                block(main.depend(on: 0), main.end(0), then: .return(nil)),
                block(main.begin(0), then: .goto(.bb(1))),
            ]
        },
        message: "the IR uses a0 at bb1, before its beginning in the order of the blocks",
    ),
    UnbegunAccess(
        testDescription: "an access passed to a call in a block that no path reaches, before the one that begins it",
        blocks: { main in
            [
                block(then: .goto(.bb(2))),
                block(main.lend(0), then: .return(nil)),
                block(main.begin(0), main.end(0), then: .return(nil)),
            ]
        },
        message: "the IR uses a0 at bb1, before its beginning in the order of the blocks",
    ),
]

/// Bodies that begin an access in a block before the one that uses it, on one of the two paths to the use.
private let accessesSomePathHasNotBegun = [
    UnbegunAccess(
        testDescription: "an access passed to a call that one of two paths hasn't begun",
        blocks: { main in
            [
                block(then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.begin(0), then: .goto(.bb(2))),
                block(main.lend(0), then: .return(nil)),
            ]
        },
        message: "the IR uses a0 at bb2, which a path reaches without beginning it",
    ),
    UnbegunAccess(
        testDescription: "a value made to depend on an access that one of two paths hasn't begun",
        blocks: { main in
            [
                block(then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.begin(0), then: .goto(.bb(2))),
                block(main.depend(on: 0), then: .return(nil)),
            ]
        },
        message: "the IR uses a0 at bb2, which a path reaches without beginning it",
    ),
]
