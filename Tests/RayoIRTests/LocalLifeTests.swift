import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR that uses a local on some path after a retirement ends its life, and what the verifier says is wrong with it.
struct RetiredUse: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// The blocks of `main`, built from the statements that lend `x`.
    let blocks: @Sendable (LendingMain) -> [BasicBlock]
    let message: String
}

@Suite("Verifying where each local lives")
struct LocalLifeTests {
    @Test(arguments: retiredUses)
    func `a use of a local on a path after its retirement is a violation that names the local and the block`(
        use: RetiredUse,
    ) throws {
        let main = try LendingMain()
        let program = try main.running(use.blocks(main))
        let violation = IRViolation(function: "main.main()", message: use.message)
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
    }

    @Test func `an index that a retired local holds is a violation`() throws {
        var program = try lowered("""
            func main() {
                let i: UInt = 1
                var a: [2 of Int] = .init(repeating: 0)
                a[i] = 3
                _ = a[0]
            }
            """)
        // `i` is `%0`, `a` is `%1`, and the checked index, which the store's place steps by, is `%2`.
        try program.changeBody(of: "main.main()") { body in
            let store = try #require(body.blocks[0].statements.firstIndex { statement in
                guard case .compute(let destination?, _, _) = statement else { return false }
                return destination.place.indexLocals == [LocalID(index: 2)]
            })
            body.blocks[0].statements.insert(.retire(LocalID(index: 2)), at: store)
        }
        let violation = IRViolation(function: "main.main()", message: "the IR uses %2 at bb0, where it is retired")
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
    }

    @Test func `a local declared again after its retirement may be used, and retired again`() throws {
        // Lowering declares `x` on each pass of the loop, and the test ends its access and retires it after its use
        // on each pass, as the ownership stage does.
        var program = try lowered("""
            func show(_ n: &Int) {}
            func main() {
                var i = 0
                while i < 3 {
                    let x = 1
                    show(x)
                    i += 1
                }
            }
            """)
        try program.changeBody(of: "main.main()") { body in
            let x = try body.local(named: "x")
            try body.insert([.end(AccessID(index: 0)), .retire(x)], afterTheCallLent: AccessID(index: 0))
        }
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
    }

    @Test func `a block that no path reaches may use a retired local, since it never runs`() throws {
        // The test ends each access after its use, as the ownership stage does, and retires `x` before its use after
        // the `return`.
        var program = try lowered(lendingAfterAReturn)
        try program.changeBody(of: "main.main()") { body in
            try body.insert([.end(AccessID(index: 0))], afterTheCallLent: AccessID(index: 0))
            try body.insert([.end(AccessID(index: 1))], afterTheCallLent: AccessID(index: 1))
            body.blocks[1].statements.insert(.retire(try body.local(named: "x")), at: 0)
        }
        #expect(IRVerifier.verify(program, from: .ownership) == nil)
    }
}

private let retiredUses = [
    RetiredUse(
        testDescription: "a use after a retirement in the same block",
        blocks: { main in [block(main.retire, main.begin(0), main.lend(0), main.end(0), then: .return(nil))] },
        message: "the IR uses %0 at bb0, where it is retired",
    ),
    RetiredUse(
        testDescription: "a use where one of the paths that join retired the local",
        blocks: { main in
            [
                block(then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.retire, then: .goto(.bb(2))),
                block(main.begin(0), main.lend(0), main.end(0), then: .return(nil)),
            ]
        },
        message: "the IR uses %0 at bb2, where it is retired",
    ),
    RetiredUse(
        testDescription: "a use that a loop's next pass reaches after the retirement",
        blocks: { main in
            [
                block(then: .goto(.bb(1))),
                block(main.begin(0), main.lend(0), main.end(0), main.retire, then: .goto(.bb(1))),
            ]
        },
        message: "the IR uses %0 at bb1, where it is retired",
    ),
    RetiredUse(
        testDescription: "uses in two blocks, of which the earlier block's is named",
        blocks: { main in
            [
                block(main.retire, then: .eitherWay(to: .bb(1), or: .bb(2))),
                block(main.begin(0), main.lend(0), main.end(0), then: .return(nil)),
                block(main.begin(1), main.lend(1), main.end(1), then: .return(nil)),
            ]
        },
        message: "the IR uses %0 at bb1, where it is retired",
    ),
]
