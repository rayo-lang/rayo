import RayoDiagnostics
import Testing

/// Functions that each borrow a place of one type, which a place of any other type doesn't fit, and a struct.
private let declarations = """
    func isBool(_ x: &Bool) {}
    func isFloat(_ x: &Float) {}
    func isDouble(_ x: &Double) {}
    struct Enemy(var hp: Int)
    """

/// The errors of a `main` that declares a local of each number type, and runs `body`.
private func errors(withLocals body: borrowing String) -> [ErrorCode] {
    errors("""
        func main() {
            var f: Float = 1.5
            var d = 2.5
            let i = 3
            let n: Int16 = 4
            \(copy body)
        }
        \(declarations)
        """)
}

struct FloatOperatorTests {
    @Test(arguments: [("f", "Float"), ("d", "Double")], ["+", "-", "*", "/"])
    func `arithmetic on two floats of one type gives that type, a literal among them too`(
        operand: (name: String, type: String),
        op: String,
    ) {
        let (name, type) = operand
        for expression in ["\(name) \(op) \(name)", "\(name) \(op) 2", "2 \(op) \(name)", "0.5 \(op) \(name)"] {
            #expect(errors(withLocals: "let r = \(expression)\nis\(type)(r)") == [])
        }
        for value in [name, "2", "0.5", "-\(name)"] {
            #expect(errors(withLocals: "\(name) \(op)= \(value)") == [])
        }
    }

    @Test(arguments: ["f", "d"], ["==", "!=", "<", "<=", ">", ">="])
    func `a comparison of two floats of one type gives a Bool, a literal among them too`(name: String, op: String) {
        for expression in ["\(name) \(op) \(name)", "\(name) \(op) 2", "0.5 \(op) \(name)"] {
            #expect(errors(withLocals: "let r = \(expression)\nisBool(r)") == [])
        }
    }

    @Test func `'-' of a float keeps its type`() {
        #expect(errors(withLocals: "let r = -f\nisFloat(r)\nlet s = -(d + 1)\nisDouble(s)") == [])
    }

    @Test(arguments: ["1 < 2.5", "2.5 >= 1", "1 + 2.5 == 3", "-1 != 0.5", "(if i > 2 { 1 } else { 2 }) < 2.5"])
    func `two untyped operands of a comparison are Doubles where a float literal is part of either`(
        comparison: String,
    ) {
        #expect(errors(withLocals: "let r = \(comparison)\nisBool(r)") == [])
    }

    @Test func `operands of an operator that takes no float are each named by their own type`() {
        #expect(errors(withLocals: "_ = 1 && 2.5") == [
            .operandTypes(op: "&&", needs: "Bool", left: "Int", right: "Double"),
        ])
        #expect(errors(withLocals: "for _ in 1...2.5 {}") == [
            .integerOperands(op: "...", left: "Int", right: "Double"),
        ])
    }

    @Test(arguments: [
        ("f + d", ErrorCode.operandsDiffer(op: "+", left: "Float", right: "Double")),
        ("f * i", .operandsDiffer(op: "*", left: "Float", right: "Int")),
        ("n - f", .operandsDiffer(op: "-", left: "Int16", right: "Float")),
        ("d < f", .operandsDiffer(op: "<", left: "Double", right: "Float")),
        ("i == d", .operandsDiffer(op: "==", left: "Int", right: "Double")),
        ("f + true", .numberOperands(op: "+", left: "Float", right: "Bool")),
        ("Enemy(hp: 1) < d", .numberOperands(op: "<", left: "Enemy", right: "Double")),
    ])
    func `an operator on two types that don't meet names both`(expression: String, expected: ErrorCode) {
        #expect(errors(withLocals: "_ = \(expression)") == [expected])
    }

    @Test(arguments: [("f += d", "+="), ("f -= i", "-="), ("f *= n", "*=")])
    func `a compound assignment of another number type names both`(statement: String, op: String) {
        let found = errors(withLocals: statement)
        #expect(found.count == 1)
        #expect(found.first?.message.hasPrefix("'\(op)' needs operands of the same type, found Float and ") == true)
    }

    @Test(arguments: [
        ("_ = 7.5 % 2.0", "%", "Double", "Double"), ("_ = f % 2", "%", "Float", "Float"),
        ("_ = d % i", "%", "Double", "Int"), ("d %= 2", "%=", "Double", "Double"),
        ("let r: Float = 7 % 2", "%", "Float", "Float"),
    ] as [(String, String, TypeName, TypeName)])
    func `'%' takes integers alone`(statement: String, op: String, left: TypeName, right: TypeName) {
        #expect(errors(withLocals: statement) == [.integerOperands(op: op, left: left, right: right)])
    }

    @Test func `the errors for operands say what the operator takes`() {
        #expect(ErrorCode.integerOperands(op: "%", left: "Double", right: "Double").message
            == "'%' needs integer operands, found Double and Double")
        #expect(ErrorCode.numberOperands(op: "+", left: "Bool", right: "Int").message
            == "'+' needs number operands, found Bool and Int")
    }

    @Test(arguments: ["let r: Int = 1.5 + 1", "let r: Int = 1 - -0.5", "_ = i + 1.5", "_ = 0.5 < i"])
    func `a float literal beside an integer, or in arithmetic that gives one, is reported`(statement: String) {
        #expect(errors(withLocals: statement) == [.floatLiteralAsInteger(type: "Int")])
    }
}
