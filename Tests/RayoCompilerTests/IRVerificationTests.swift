import RayoCheckedProgram
@testable import RayoCompiler
import RayoDiagnostics
import RayoIR
import RayoOwnership
import Testing

/// IR that breaks one of the IR's rules, the stage that gave it, and what the verifier says is wrong with it. No stage
/// given a checked program gives such IR, so the test breaks the rule in the IR the stage gives for
/// `lendingAndIndexing`.
struct BrokenIR: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let stage: IRStage
    /// Breaks the rule in the body of `main`, which has one block.
    let breaking: @Sendable (inout IRBody) throws -> Void
    let message: String
}

/// A program whose `main` lends the `let` `total` (`%0`) to `show`, which borrows it, and reads the element of the
/// array `a` (`%1`) at the index `i` (`%2`), which lowering checks into the temporary `%3`.
private let lendingAndIndexing = """
    func show(_ n: &Int) {}
    func main() {
        let total = 1
        show(total)
        let a: [2 of Int] = [1, 2]
        let i: UInt = 1
        _ = a[i]
    }
    """

@Suite("Verifying the IR a stage gives")
struct IRVerificationTests {
    @Test(arguments: brokenInTheIREveryBuildChecks + brokenWhereOnlyADebugBuildChecks)
    func `in a debug build, IR from either stage that breaks any rule stops the compile with an internal error`(
        broken: BrokenIR,
    ) throws {
        let program = try brokenIR(broken)
        #expect(throws: CompilationError.failed("internal error: in 'main.main()': \(broken.message)")) {
            try Compiler.verified(program, from: broken.stage, in: .debug)
        }
    }

    @Test(arguments: brokenInTheIREveryBuildChecks)
    func `in a release build, the emitter's IR that breaks a rule the emitter takes as given stops the compile`(
        broken: BrokenIR,
    ) throws {
        let program = try brokenIR(broken)
        #expect(throws: CompilationError.failed("internal error: in 'main.main()': \(broken.message)")) {
            try Compiler.verified(program, from: broken.stage, in: .release)
        }
    }

    @Test(arguments: brokenWhereOnlyADebugBuildChecks)
    func `in a release build, lowering's IR, and where accesses end, go on unchecked`(
        broken: BrokenIR,
    ) throws {
        let program = try brokenIR(broken)
        #expect(try Compiler.verified(program, from: broken.stage, in: .release) == program)
    }

    @Test(arguments: [IRStage.lowering, .ownership], [CompilerBuild.debug, .release])
    func `IR that keeps its rules goes on as it is`(stage: IRStage, build: CompilerBuild) throws {
        let ir = try stageIR(of: lendingAndIndexing, from: stage)
        #expect(try Compiler.verified(ir, from: stage, in: build) == ir)
    }

    @Test(arguments: [CompilerBuild.debug, .release])
    func `the IR the ownership stage gives for rounds of checked indices keeps every rule either build checks`(
        build: CompilerBuild,
    ) throws {
        let owned = try stageIR(of: mainOfRounds(4), from: .ownership)
        #expect(try Compiler.verified(owned, from: .ownership, in: build) == owned)
    }

    @Test(arguments: [CompilerBuild.debug, .release])
    func `the IR the ownership stage gives for loops in a row, each retiring its own locals, keeps every rule`(
        build: CompilerBuild,
    ) throws {
        let owned = try stageIR(of: mainOfRetiringLoops(3), from: .ownership)
        #expect(try Compiler.verified(owned, from: .ownership, in: build) == owned)
    }
}

/// The IR that `stage` gives for `source`, which must check with no error.
private func stageIR(of source: String, from stage: IRStage) throws -> IRProgram {
    var errors: [Diagnostic] = []
    let readSource = { (_: String) in Array(source.utf8) }
    let checked = try #require(try Compiler.checkedProgram("main.rayo", readFile: readSource, errors: &errors))
    try #require(errors.allSatisfy { $0.severity != .error })
    let lowered = Lowering.lower(checked.program)
    guard stage == .ownership else { return lowered }

    let (owned, ownershipErrors) = OwnershipChecker.check(lowered)
    try #require(ownershipErrors.isEmpty)
    return owned
}

/// The IR that `broken.stage` gives for `lendingAndIndexing`, with `main`'s body broken by `broken.breaking`.
private func brokenIR(_ broken: BrokenIR) throws -> IRProgram {
    var ir = try stageIR(of: lendingAndIndexing, from: broken.stage)
    let main = try #require(ir.main)
    var body = try #require(ir.bodies[main])
    try broken.breaking(&body)
    ir.bodies[main] = body
    return ir
}

/// A `main` that takes `count` rounds over the array `a` of four Ints. Each round finds an element at an index a `let`
/// of its own holds, and keeps the element, plus the round's number, in `s` where that is larger, or else stores `s` in
/// the element.
private func mainOfRounds(_ count: Int) -> String {
    let rounds = (0..<count).map { round in
        """
            let i\(round): UInt = \(round % 4)
            let x\(round) = a[i\(round)] + \(round)
            if x\(round) > s { s = consume x\(round) } else { a[i\(round)] = copy s }
        """
    }
    return """
        func main() {
            var a: [4 of Int] = [1, 2, 3, 4]
            var s = 0
        \(rounds.joined(separator: "\n"))
            print(s)
            print(a[0])
        }
        """
}

/// A `main` that runs `count` loops in a row, each over a count and a value of its own, which the ownership stage
/// retires as the loop ends, and which lends each value to `show`.
private func mainOfRetiringLoops(_ count: Int) -> String {
    let loops = (0..<count).map { loop in
        """
            var c\(loop): UInt = 0
            while c\(loop) < 8 {
                let v\(loop) = Int(c\(loop))
                show(v\(loop))
                c\(loop) += 1
            }
        """
    }
    return "func show(_ n: &Int) {}\nfunc main() {\n" + loops.joined(separator: "\n") + "\n}"
}

/// Makes `main` return `true`, though it returns nothing.
private func returningTrue(_ body: inout IRBody) {
    body.blocks[0].terminator = .return(.constant(.bool(true)))
}

/// The position, in the first block of `body`, of the statement that begins the access `main` lends `show`.
private func lendOfTotal(in body: IRBody) throws -> Int {
    try #require(body.blocks[0].statements.firstIndex { beginning(of: $0) != nil })
}

/// The access that `statement` begins, or nil where it begins none.
private func beginning(of statement: Statement) -> Access? {
    guard case .begin(_, let access) = statement else { return nil }
    return access
}

/// Makes `main` store the index it reads `a` at without checking it against `a`'s count.
private func uncheckingTheIndex(_ body: inout IRBody) throws {
    let check = try #require(body.blocks[0].statements.firstIndex { unchecking($0) != nil })
    body.blocks[0].statements[check] = try #require(unchecking(body.blocks[0].statements[check]))
}

/// `statement`, which checks an index, with the index stored unchecked; nil where it checks no index.
private func unchecking(_ statement: Statement) -> Statement? {
    guard case .compute(let index, .index(let operand, _), let range) = statement else { return nil }
    return .compute(destination: index, value: .operand(operand), range: range)
}

/// Makes `main` retire `total` before the access that lends it to `show` begins.
private func retiringTotalBeforeItsLend(_ body: inout IRBody) throws {
    body.blocks[0].statements.insert(.retire(LocalID(index: 0)), at: try lendOfTotal(in: body))
}

/// Moves the beginning of the access that lends `total` to `show` into a block of its own, after the block that uses
/// the access. The entry goes on to it, and it goes back to the use.
private func beginningTheLendAfterItsUse(_ body: inout IRBody) throws {
    let statements = body.blocks[0].statements
    let begin = try lendOfTotal(in: body)
    body.blocks = [
        BasicBlock(statements: Array(statements[..<begin]), terminator: .goto(BlockID(index: 2))),
        BasicBlock(statements: Array(statements[(begin + 1)...]), terminator: body.blocks[0].terminator),
        BasicBlock(statements: [statements[begin]], terminator: .goto(BlockID(index: 1))),
    ]
}

private let uncheckedIndexMessage =
    "the IR indexes an array of 2 elements at %3, which it changes without checking it is below 2"
private let typeMessage = "the IR returns a value of type Bool from a function that returns Void"
private let retiredUseMessage = "the IR uses %0 at bb0, where it is retired"

/// IR the ownership stage gives, which the emitter receives, broken in a way every build of `rayoc` checks.
private let brokenInTheIREveryBuildChecks = [
    BrokenIR(
        testDescription: "the ownership stage's IR that breaks its types",
        stage: .ownership,
        breaking: returningTrue,
        message: typeMessage,
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR whose path reaches an 'unreachable'",
        stage: .ownership,
        breaking: { $0.blocks[0].terminator = .unreachable },
        message: "the IR reaches bb0, which ends in unreachable",
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR that begins a modify access to a 'let'",
        stage: .ownership,
        breaking: { body in
            // After the rest of `main`, a second access to `total` modifies it.
            var access = try #require(beginning(of: body.blocks[0].statements[try lendOfTotal(in: body)]))
            access.kind = .modify
            body.blocks[0].statements += [.begin(AccessID(index: 1), access), .end(AccessID(index: 1))]
        },
        message: "the IR begins a modify access to %0, the let 'total', which may not change so",
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR that finds an element at an unchecked index",
        stage: .ownership,
        breaking: uncheckingTheIndex,
        message: uncheckedIndexMessage,
    ),
    // The types are checked before the indices, since the index check takes each place's type as given.
    BrokenIR(
        testDescription: "the ownership stage's IR that breaks its types after an unchecked index",
        stage: .ownership,
        breaking: { body in
            try uncheckingTheIndex(&body)
            returningTrue(&body)
        },
        message: typeMessage,
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR that uses a retired local",
        stage: .ownership,
        breaking: retiringTotalBeforeItsLend,
        message: retiredUseMessage,
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR that uses an access in a block before the one that begins it",
        stage: .ownership,
        breaking: beginningTheLendAfterItsUse,
        message: "the IR uses a0 at bb1, before its beginning in the order of the blocks",
    ),
    // The rules every stage's IR keeps are checked before where locals retire, as a debug build checks them.
    BrokenIR(
        testDescription: "the ownership stage's IR that breaks its types after a use of a retired local",
        stage: .ownership,
        breaking: { body in
            try retiringTotalBeforeItsLend(&body)
            returningTrue(&body)
        },
        message: typeMessage,
    ),
]

/// IR broken in a way only a debug build of `rayoc` checks: lowering's IR, whatever rule it breaks, and the ownership
/// stage's IR where its accesses end.
private let brokenWhereOnlyADebugBuildChecks = [
    BrokenIR(
        testDescription: "lowering's IR that breaks its types",
        stage: .lowering,
        breaking: returningTrue,
        message: typeMessage,
    ),
    BrokenIR(
        testDescription: "lowering's IR that finds an element at an unchecked index",
        stage: .lowering,
        breaking: uncheckingTheIndex,
        message: uncheckedIndexMessage,
    ),
    BrokenIR(
        testDescription: "lowering's IR that retires a local",
        stage: .lowering,
        breaking: { $0.blocks[0].statements.append(.retire(LocalID(index: 0))) },
        message: "the IR retires %0 at bb0, though only the ownership stage retires a local",
    ),
    BrokenIR(
        testDescription: "the ownership stage's IR that leaves an access unended",
        stage: .ownership,
        breaking: { $0.blocks[0].statements.removeAll { $0 == .end(AccessID(index: 0)) } },
        message: "the IR leaves the function at bb0 without ending a0",
    ),
]
