import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// The expression that `_ = expression` drops, with each operator's operands in parentheses around it, as the parser
/// groups them.
private func grouping(of expression: String) throws -> String {
    let (file, diagnostics) = parseSource("func f() {\n    _ = \(expression)\n}")
    try #require(diagnostics.isEmpty, "\(diagnostics)")
    let statement = try #require(file.firstFunctionBody?.statements.first)
    guard case .drop(let dropped) = statement.kind else {
        throw NotADrop()
    }
    return grouped(dropped)
}

/// The source a test parsed doesn't hold the function of one `_ =` statement it writes.
private struct NotADrop: Error {}

/// The source a test parsed doesn't hold the function of one assignment it writes.
private struct NotAnAssignment: Error {}

/// `expression` as source text, with each operator and its operands in parentheses.
private func grouped(_ expression: Expr) -> String {
    switch expression.kind {
    case .parenthesized(let inner):
        grouped(inner)
    case .intLiteral(let magnitude):
        magnitude.description
    case .boolLiteral(let value):
        "\(value)"
    case .name(.unqualified, let identifier):
        identifier.text
    case .name(.implicit, let identifier):
        ".\(identifier.text)"
    case .name(.explicit(let base), let identifier):
        "\(grouped(base)).\(identifier.text)"
    case .unary(let op, let operand):
        "(\(op.rawValue) \(grouped(operand)))"
    case .binary(let op, let left, let right):
        "(\(grouped(left)) \(op.rawValue) \(grouped(right)))"
    case .copy(let place):
        "(copy \(grouped(place)))"
    case .consume(let place):
        "(consume \(grouped(place)))"
    case .reference(let place):
        "(& \(grouped(place)))"
    case .mutableReference(let place):
        "(mutable \(grouped(place)))"
    case .unsafe(let operand):
        "(unsafe \(grouped(operand)))"
    case .range(let op, let lower, let upper):
        "(\(grouped(lower)) \(op.rawValue) \(grouped(upper)))"
    // A postfix binds tighter than any operator, so it is written as the source writes it.
    case .element(let base, let index):
        "\(grouped(base))[\(grouped(index))]"
    case .call(let callee, let arguments):
        "\(grouped(callee))(\(arguments.map(grouped).joined(separator: ", ")))"
    // The tests write no other expression.
    default:
        "\(expression.kind)"
    }
}

/// `argument` as source text, its label before its value where it has one, with the value's operators grouped.
private func grouped(_ argument: Argument) -> String {
    let value = grouped(argument.value)
    return if let label = argument.label {
        "\(label): \(value)"
    } else {
        value
    }
}

struct PrecedenceTests {
    @Test(arguments: BinaryOperator.allCases)
    func `each binary operator parses as itself`(op: BinaryOperator) throws {
        #expect(try grouping(of: "a \(op.rawValue) b") == "(a \(op.rawValue) b)")
    }

    @Test(arguments: UnaryOperator.allCases)
    func `each prefix operator parses as itself`(op: UnaryOperator) throws {
        #expect(try grouping(of: "\(op.rawValue) a") == "(\(op.rawValue) a)")
    }

    @Test(arguments: AssignOperator.allCases)
    func `each assignment operator parses as itself`(op: AssignOperator) throws {
        let (file, diagnostics) = parseSource("func f() {\n    a \(op.rawValue) 1\n}")
        try #require(diagnostics.isEmpty, "\(diagnostics)")
        let statement = try #require(file.firstFunctionBody?.statements.first)
        guard case .assign(_, let parsed, _) = statement.kind else {
            throw NotAnAssignment()
        }
        #expect(parsed == op)
    }

    @Test(arguments: [
        ("2 + 3 * 4", "(2 + (3 * 4))"), ("2 * 3 + 4", "((2 * 3) + 4)"), ("10 - 4 - 3", "((10 - 4) - 3)"),
        ("(2 + 3) * 4", "((2 + 3) * 4)"), ("20 % 6 / 2", "((20 % 6) / 2)"), ("24 / 4 / 2", "((24 / 4) / 2)"),
    ])
    func `'*', '/' and '%' bind tighter than '+' and '-', and operators of one level group from the left`(
        expression: String,
        expected: String,
    ) throws {
        #expect(try grouping(of: expression) == expected)
    }

    @Test(arguments: [
        ("1 + 2 < 2 * 2", "((1 + 2) < (2 * 2))"), ("1 < 2 == true", "((1 < 2) == true)"),
        ("2 >= 2 != false", "((2 >= 2) != false)"), ("true || false && false", "(true || (false && false))"),
        ("false && true || true", "((false && true) || true)"), ("1 == 1 && 2 > 3", "((1 == 1) && (2 > 3))"),
    ])
    func `arithmetic binds tighter than comparison, comparison than '&&', and '&&' than '||'`(
        expression: String,
        expected: String,
    ) throws {
        #expect(try grouping(of: expression) == expected)
    }

    @Test(arguments: [
        ("0..<n + 1", "(0 ..< (n + 1))"),
        ("a - 1...b * 2", "((a - 1) ... (b * 2))"),
        ("a..<b == c", "((a ..< b) == c)"),
        ("a...b..<c", "((a ... b) ..< c)"),
        ("-a..<copy b", "((- a) ..< (copy b))"),
    ])
    func `a range binds looser than arithmetic, and tighter than comparison`(
        expression: String,
        expected: String,
    ) throws {
        #expect(try grouping(of: expression) == expected)
    }

    @Test(arguments: [
        ("-((a + b) * c)", "(- ((a + b) * c))"),
        ("-0", "(- 0)"),
        ("-9223372036854775808", "(- 9223372036854775808)"),
        ("18446744073709551615", "18446744073709551615"),
        ("- -5", "(- (- 5))"),
        ("-5 + 2", "((- 5) + 2)"),
        ("-(5) + 2", "((- 5) + 2)"),
        ("-5.value", "(- 5.value)"),
        ("copy a + 1", "((copy a) + 1)"),
        ("!false && false", "((! false) && false)"), ("consume a + 1", "((consume a) + 1)"), ("&a + 1", "((& a) + 1)"),
        ("mutable a + 1", "((mutable a) + 1)"), ("&make().x + 1", "((& make().x) + 1)"),
        ("mutable make(2)[0] * 3", "((mutable make(2)[0]) * 3)"),
        ("&make(1 + 2, by: a).x - 1", "((& make((1 + 2), by: a).x) - 1)"),
        ("mutable &a.x + 1", "((mutable (& a.x)) + 1)"),
    ])
    func `prefix operators, 'copy', 'consume', '&' and 'mutable' bind tighter than binary operators`(
        expression: String,
        expected: String,
    ) throws {
        #expect(try grouping(of: expression) == expected)
    }

    @Test(arguments: [
        ("unsafe a + b", "((unsafe a) + b)"), ("unsafe (a + b)", "(unsafe (a + b))"),
        ("unsafe a.b(1)[0]", "(unsafe a.b(1)[0])"), ("-unsafe a", "(- (unsafe a))"),
        ("unsafe -a * 2", "((unsafe (- a)) * 2)"), ("unsafe mutable a", "(unsafe (mutable a))"),
    ])
    func `'unsafe' before an expression takes the unary expression after it, as a prefix operator does`(
        expression: String,
        expected: String,
    ) throws {
        #expect(try grouping(of: expression) == expected)
    }
}
