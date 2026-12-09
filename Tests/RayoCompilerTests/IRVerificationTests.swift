@testable import RayoCompiler
import RayoDiagnostics
import RayoIR
import RayoOwnership
import Testing

/// A program whose `main` lends the `let` `total` to `show`, which borrows it, and reads the element of the array `a`
/// at the index `i`, which lowering checks.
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
