import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The errors that parsing `body`, as the body of a function, reports.
private func errors(_ body: String) -> [ErrorCode] {
    parseSource("func f() {\n    \(body)\n}").diagnostics.map(\.code)
}

/// The statements of a function whose body is `body`.
private func statements(_ body: String) throws -> [Stmt] {
    let file = parseSource("func f() {\n    \(body)\n}").file
    return try #require(file.firstFunctionBody).statements
}

struct ForLoopTests {
    @Test(arguments: [
        ("for i in 0..<n { a; b }", "i", false, 2),
        ("for _ in 0...3 {}", "_", false, 0),
        ("for e in &enemies where e.hp > 0 { a }", "e", true, 1),
        ("for e in consume enemies\n{ a }", "e", false, 1),
    ])
    func `a 'for' loop holds its name, its subject, its 'where' condition and its body`(
        source: String,
        name: String,
        hasCondition: Bool,
        statementCount: Int,
    ) throws {
        #expect(errors(source) == [])
        guard case .forStmt(let loop) = try statements(source)[0].kind else {
            Issue.record("expected '\(source)' to be a 'for' loop")
            return
        }
        #expect(loop.name.text == name)
        #expect((loop.condition != nil) == hasCondition)
        #expect(loop.body.statements.count == statementCount)
    }

    @Test(arguments: [("0..<n", RangeOperator.halfOpen), ("0...n", .closed)])
    func `a range holds its operator and its two bounds`(source: String, expected: RangeOperator) throws {
        guard case .drop(let expression) = try statements("_ = \(source)")[0].kind,
              case .range(let op, let lower, let upper) = expression.kind else {
            Issue.record("expected '\(source)' to be a range")
            return
        }
        #expect(op == expected)
        guard case .intLiteral(0) = lower.kind else {
            Issue.record("expected the lower bound to be 0, found \(lower.kind)")
            return
        }
        #expect(upper.unqualifiedName?.text == "n")
    }

    @Test(arguments: [
        ("for in 0..<3 { }", ErrorCode.missingLoopName(found: .token("in"))),
        ("for 3 in 0..<3 { }", .missingLoopName(found: .token("3"))),
        ("for i 0..<3 { }", .missingLoopIn(found: .token("0"))),
        ("for i { }", .missingLoopIn(found: .token("{"))),
        ("for i in { }", .missingExpression(found: .token("{"))),
        ("for i in 0..< { }", .missingExpression(found: .token("{"))),
        ("for i in 0..<3", .missingBlock(found: .newline)),
        ("for i in 0..<3 where { }", .missingExpression(found: .token("{"))),
    ])
    func `a 'for' loop that leaves out a part is one error, and the code after it is still parsed`(
        source: String,
        expected: ErrorCode,
    ) throws {
        #expect(errors("\(source)\n    copy") == [expected, .missingCopiedName(found: .newline)])
        #expect(try statements("\(source)\n    a").count == 2)
    }

    @Test(arguments: [
        (ErrorCode.missingLoopName(found: .token("in")), "expected the loop's name after 'for', found 'in'"),
        (.missingLoopIn(found: .token("{")), "expected 'in' after the loop's name, found '{'"),
    ])
    func `an error in a loop's header says what is missing`(code: ErrorCode, message: String) {
        #expect(code.message == message)
    }
}
