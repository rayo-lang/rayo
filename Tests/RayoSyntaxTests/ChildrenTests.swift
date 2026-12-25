import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// The statements of the body of `source`'s one function.
private func statements(of source: String) throws -> [Stmt] {
    let file = parseSource(source).file
    return try #require(file.firstFunctionBody).statements
}

/// Each of `children` as `source` writes it: an expression as its text, and a block as `{n}`, where `n` counts its
/// statements.
private func summaries(of children: [SyntaxChild], in source: String) -> [String] {
    let bytes = Array(source.utf8)
    return children.map { child in
        switch child {
        case .expression(let expr): text(of: expr, in: bytes)
        case .block(let block): "{\(block.statements.count)}"
        }
    }
}

/// The text that `expr` covers in the source whose bytes are `bytes`.
private func text(of expr: Expr, in bytes: [UInt8]) -> String {
    String(decoding: bytes[expr.location.start.offset..<expr.location.end.offset], as: UTF8.self)
}

struct ChildrenTests {
    @Test(arguments: [
        ("g()", ["g"]),
        ("g(a, b[i])", ["g", "a", "b[i]"]),
        ("player.move(x: a, y: b)", ["player.move", "a", "b"]),
        ("when e { .a, .b where ok {} else { x } }", ["e", ".a", ".b", "ok", "{0}", "{1}"]),
        ("a.b", ["a"]),
        ("copy a.b", ["a.b"]),
        ("consume a[i]", ["a[i]"]),
        ("&a.b[i]", ["a.b[i]"]),
        ("mutable a[i].b", ["a[i].b"]),
        ("mutable &a", ["&a"]),
        ("-a", ["a"]),
        ("-42", ["42"]),
        ("((a + b))", ["(a + b)"]),
        ("(a + b) * c", ["(a + b)", "c"]),
        ("((x))", ["(x)"]),
        ("-0xff", ["0xff"]),
        ("-1.5e3", ["1.5e3"]),
        ("a && b + c", ["a", "b + c"]),
        ("a..<b + c", ["a", "b + c"]),
        ("[a, 1]", ["a", "1"]),
        ("if c { 1 } else { a\n    b }", ["c", "{1}", "{2}"]),
        ("if c { 1 }", ["c", "{1}"]),
        ("unsafe a.b", ["a.b"]),
        ("unsafe { a\n    b }", ["{2}"]),
        ("1", []),
        ("a", []),
        (".zero", []),
    ])
    func `an expression's children are the expressions and blocks it holds, in source order`(
        expression: String, expected: [String],
    ) throws {
        let source = "func f() {\n    _ = \(expression)\n}"
        guard case .drop(let expr) = try statements(of: source)[0].kind else {
            Issue.record("expected '_ = \(expression)' to drop a value")
            return
        }
        #expect(summaries(of: expr.children, in: source) == expected)
    }

    @Test(arguments: [
        ("let a = 1, b, c = d", ["1", "d"]),
        ("a += b", ["a", "b"]),
        ("_ = a", ["a"]),
        ("a", ["a"]),
        ("return a", ["a"]),
        ("return", []),
        ("if c { 1 } else { a\n    b }", ["if c { 1 } else { a\n    b }"]),
        ("while c { break }", ["c", "{1}"]),
        ("for i in a..<b { c }", ["a..<b", "{1}"]),
        ("for e in &a where e.ok {}", ["&a", "e.ok", "{0}"]),
        ("unsafe { a\n    b }", ["unsafe { a\n    b }"]),
        ("static if c { 1 } else { a\n    b }", ["c", "{1}", "{2}"]),
        ("static if c {}", ["c", "{0}"]),
        ("static if == {}", ["{0}"]),
        ("static if c {} else static if d { a } else { a\n    b }", ["c", "{0}", "d", "{1}", "{2}"]),
        ("static if c {} else static if d {} else static if e {}", ["c", "{0}", "d", "{0}", "e", "{0}"]),
        ("static if c {} else { static if d { a } }", ["c", "{0}", "{1}"]),
        ("break", []),
        ("continue", []),
        ("let = 1", []),
    ])
    func `a statement's children are the expressions and blocks it holds, in source order`(
        statement: String, expected: [String],
    ) throws {
        let source = "func f() {\n    \(statement)\n}"
        #expect(summaries(of: try statements(of: source)[0].children, in: source) == expected)
    }
}
