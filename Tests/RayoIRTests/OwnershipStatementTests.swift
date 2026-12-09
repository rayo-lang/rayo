import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR that holds a statement only the ownership stage writes, and what the verifier says is wrong with it as lowering's
/// IR. Lowering writes no such statement, so the test writes it into the IR its source lowers to.
struct OwnershipStatement: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `main` runs, which may call `show`, a function that borrows an Int.
    let main: String
    /// The statement the test adds to the end of `main`'s block `bb1`.
    let statement: Statement
    let message: String
}

@Suite("Verifying that lowering's IR holds only the statements lowering writes")
struct OwnershipStatementTests {
    @Test(arguments: ownershipStatements)
    func `an end or a retirement in lowering's IR is a violation that names the statement and the block`(
        statement: OwnershipStatement,
    ) throws {
        let program = try adding(statement)
        let violation = IRViolation(function: "main.main()", message: statement.message)
        #expect(IRVerifier.verify(program, from: .lowering) == violation)
    }

    @Test(arguments: ownershipStatements)
    func `an end or a retirement in the ownership stage's IR is no violation`(statement: OwnershipStatement) throws {
        #expect(IRVerifier.verify(try adding(statement), from: .ownership) == nil)
    }
}

/// The IR of a program whose `main` runs `statement.main`, with `statement.statement` added to the end of `bb1`.
private func adding(_ statement: OwnershipStatement) throws -> IRProgram {
    var program = try lowered("func show(_ n: &Int) {}\nfunc main() {\n\(statement.main)\n}")
    try program.changeBody(of: "main.main()") { $0.blocks[1].statements.append(statement.statement) }
    return program
}

private let ownershipStatements = [
    OwnershipStatement(
        testDescription: "an end of an access",
        main: "let x = 1\nif x > 0 { show(x) }",
        statement: .end(AccessID(index: 0)),
        message: "the IR ends a0 at bb1, though only the ownership stage ends an access",
    ),
    OwnershipStatement(
        testDescription: "a retirement of a local",
        main: "let x = 1\nif x > 0 { _ = x }",
        statement: .retire(LocalID(index: 0)),
        message: "the IR retires %0 at bb1, though only the ownership stage retires a local",
    ),
]
