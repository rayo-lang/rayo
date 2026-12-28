import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// The expressions that end with a block, each as the source writes it and as `shape` names it.
private let blockExpressions = [
    ("if c { 1 } else { 2 }", "if"),
    ("if c { 1 } else if d { 2 } else { 3 }", "if"),
    ("when e { .a { 1 } .b { 2 } }", "when"),
    ("unsafe { 1 }", "unsafe"),
]

/// The statements of a function whose body is `body`, each written as `shape` gives it.
private func statements(_ body: String) throws -> [String] {
    let (file, diagnostics) = parseSource("func f() {\n    \(body)\n}")
    try #require(diagnostics.isEmpty, "\(diagnostics)")
    return try #require(file.firstFunctionBody).statements.map(shape)
}

/// A statement's operators, postfixes and assignment, with each operator and its operands in parentheses.
private func shape(_ statement: Stmt) -> String {
    switch statement.kind {
    case .expression(let value):
        shape(value)
    case .assign(let target, let op, let value):
        "\(shape(target)) \(op.rawValue) \(shape(value))"
    default:
        "another statement"
    }
}

/// An expression's operators and postfixes, with an expression that ends with a block named by its keyword.
private func shape(_ expression: Expr) -> String {
    switch expression.kind {
    case .if:
        "if"
    case .when:
        "when"
    case .unsafeBlock:
        "unsafe"
    case .intLiteral(let magnitude):
        magnitude.description
    case .arrayLiteral(let elements):
        "[\(elements.map(shape).joined(separator: ", "))]"
    case .parenthesized(let inner):
        "(\(shape(inner)))"
    case .name(.unqualified, let identifier):
        identifier.text
    case .name(.explicit(let base), let identifier):
        "\(shape(base)).\(identifier.text)"
    case .element(let base, let index):
        "\(shape(base))[\(shape(index))]"
    case .unary(let op, let operand):
        "(\(op.rawValue)\(shape(operand)))"
    case .binary(let op, let left, let right):
        "(\(shape(left)) \(op.rawValue) \(shape(right)))"
    case .range(let op, let lower, let upper):
        "(\(shape(lower)) \(op.rawValue) \(shape(upper)))"
    default:
        "another expression"
    }
}

struct `An expression that ends with a block, at the start of a statement,` {
    @Test(arguments: blockExpressions, [
        (" + 1", "(_ + 1)"),
        (" - 1 * 2", "(_ - (1 * 2))"),
        (" == 1 && c", "((_ == 1) && c)"),
        (" ..< 3", "(_ ..< 3)"),
        (".x", "_.x"),
        ("[0].x * 2", "(_[0].x * 2)"),
        (".x += 1", "_.x += 1"),
        // A line that starts with a `.`, or with an operator that is always binary, joins the one above.
        ("\n    .x", "_.x"),
        ("\n    + 1", "(_ + 1)"),
    ])
    func `takes the operators, members and elements after it`(
        block: (source: String, name: String),
        rest: (source: String, shape: String),
    ) throws {
        let expected = rest.shape.replacing("_", with: block.name)
        #expect(try statements(block.source + rest.source) == [expected])
    }

    @Test(arguments: blockExpressions + [("if c {}", "if"), ("if c {} else if d {}", "if")], [
        ("-a", "(-a)"),
        ("(a)", "(a)"),
        ("[a]", "[a]"),
        ("a = 1", "a = 1"),
        ("if c {}", "if"),
        ("unsafe {}", "unsafe"),
    ])
    func `is the whole statement where the next line, or a ';', starts another`(
        block: (source: String, name: String),
        next: (source: String, shape: String),
    ) throws {
        #expect(try statements("\(block.source)\n    \(next.source)") == [block.name, next.shape])
        #expect(try statements("\(block.source); \(next.source)") == [block.name, next.shape])
    }

    @Test(arguments: blockExpressions)
    func `takes no call, since only a name can be called`(block: (source: String, name: String)) {
        #expect(parseSource("func f() { \(block.source)(1) }").diagnostics.map(\.code) == [
            .unendedStatement(found: .token("(")),
        ])
    }
}
