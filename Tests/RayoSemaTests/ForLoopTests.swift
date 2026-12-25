import RayoDiagnostics
import Testing

private let integerTypes = [
    "Int", "UInt", "Int8", "Int16", "Int32", "Int64", "UInt8", "UInt16", "UInt32", "UInt64",
]

struct RangeLoopTests {
    @Test(arguments: integerTypes)
    func `a loop's name has the type of the range's bounds, whichever of them is a literal`(type: String) {
        // A place fits only a reference to its own type, so the calls say which type the name has.
        let source = """
            func f(_ n: \(type)) {
                for i in 0..<n { g(&i) }
                for i in n...9 { g(&i) }
            }
            func g(_ x: &\(type)) {}
            func main() { f(3) }
            """
        #expect(errors(source) == [])
    }

    @Test func `two literal bounds make the name an Int`() {
        #expect(errorLines(inMain: "for i in 0..<3 { g(&i) }", beside: "func g(_ x: &Int) {}") == [])
    }

    @Test func `bounds of two widths meet at the wider one`() {
        let source = """
            func f(_ low: Int16, _ high: Int32) {
                for i in low..<high { g(&i) }
                for i in high...low { g(&i) }
            }
            func g(_ x: &Int32) {}
            func main() { f(1, 2) }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("0..<true", ErrorCode.integerOperands(op: "..<", left: "Int", right: "Bool"), "0..<true"),
        ("false...true", .integerOperands(op: "...", left: "Bool", right: "Bool"), "false...true"),
        ("0..<Enemy(hp: 1)", .integerOperands(op: "..<", left: "Int", right: "Enemy"), "0..<Enemy(hp: 1)"),
        ("a..<b", .operandsDiffer(op: "..<", left: "Int", right: "UInt"), "a..<b"),
        ("0..<missing", .notDeclared(name: "missing"), "missing"),
    ])
    func `a bound that isn't an integer, or two whose types don't meet, are reported once, by their types`(
        range: String,
        expected: ErrorCode,
        text: String,
    ) {
        let source = """
            func main() {
                let a = 1
                let b: UInt = 2
                print(a)
                print(b)
                for i in \(range) { print(i) }
            }
            struct Enemy(var hp: Int)
            """
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [text])
    }

    @Test(arguments: ["let r = 0..<3", "_ = 0...3", "print(0..<3)", "for i in 0..<3..<5 { print(i) }"])
    func `a range anywhere but a loop's subject is reported`(statement: String) {
        #expect(codesAndCoverage(inMain: statement).codes == [.unsupportedRange])
    }

    @Test func `the error for a range says where one is supported`() {
        #expect(ErrorCode.unsupportedRange.message == "a range is only supported as the subject of a 'for' loop")
    }

    @Test(arguments: [("3", "Int" as TypeName), ("true", "Bool"), ("Enemy(hp: 1)", "Enemy"), ("&n", "Int")])
    func `a subject of a type no loop goes over is reported by its type, and its name isn't`(
        subject: String,
        type: TypeName,
    ) {
        let source = """
            func main() {
                let n = 1
                print(n)
                for i in \(subject) { print(i) }
                missing()
            }
            struct Enemy(var hp: Int)
            """
        #expect(errors(source) == [.notIterable(type: type), .notDeclared(name: "missing")])
    }

    @Test(arguments: [("[]", ErrorCode.emptyArrayLiteral), (".none", .implicitMemberWithoutType(name: "none"))])
    func `a subject that has no type is one error, which says why`(subject: String, expected: ErrorCode) {
        #expect(codesAndCoverage(inMain: "for i in \(subject) { print(i) }").codes == [expected])
    }
}

struct LoopNameTests {
    @Test func `a loop's name is in scope in its condition and its body alone`() {
        #expect(errorLines(inMain: "for i in 0..<3 where i > 1 { print(i) }\nprint(i)") == [
            "3:7: error[E0206]: 'i' isn't declared",
        ])
        #expect(errorLines(inMain: "for i in 0..<i { print(i) }") == ["2:14: error[E0206]: 'i' isn't declared"])
        #expect(errors(mainSource("for i in 0..<3 { print(i) }\nfor i in 0..<3 { print(i) }")) == [])
    }

    @Test(arguments: [
        "let i = 1\nprint(i)\nfor i in 0..<3 { print(i) }",
        "for i in 0..<3 {\nfor i in 0..<3 { print(i) }\n}",
        "for i in 0..<3 {\nlet i = 1\nprint(i)\n}",
    ])
    func `a loop's name and the locals around and in the loop can't share a name`(body: String) {
        #expect(errors(mainSource(body)) == [.alreadyDeclared(name: "i")])
    }

    @Test func `'_' names nothing, in as many loops as write it`() {
        #expect(errors(mainSource("for _ in 0..<3 {\nfor _ in 0...3 {}\n}")) == [])
        #expect(errors(mainSource("for _ in 0..<3 { print(_) }")) == [.underscoreValue])
    }

    @Test(arguments: ["i += 1", "i = 2"])
    func `a loop's name can't be assigned as a whole`(assignment: String) {
        #expect(errorLines(inMain: "for i in 0..<3 { \(assignment) }") == [
            "2:18: error[E0326]: 'i' is bound by a 'when' or a 'for', so it can't be assigned as a whole",
        ])
    }

    @Test func `a condition that isn't a Bool is reported, and the body is still checked`() {
        #expect(errors(mainSource("for i in 0..<3 where i { missing() }")) == [
            .typeMismatch(expected: "Bool", found: "Int"), .notDeclared(name: "missing"),
        ])
    }

    @Test func `'break' and 'continue' may stand in a loop's body and condition, and not in its subject`() {
        #expect(errors(mainSource("for _ in 0..<3 { break }\nfor _ in 0..<3 { continue }")) == [])
        #expect(errors(mainSource("for _ in 0..<3 where if true { break } else { true } {}")) == [])
        let inSubject = "for _ in 0..<(if true { break } else { 3 }) {}"
        #expect(errors(mainSource(inSubject)) == [.outsideLoop(keyword: "break")])
    }

    @Test func `a function whose only 'return' is in a loop can reach its end, since the loop may run no pass`() {
        let source = "func main() { print(f()) }\nfunc f() -> Int {\nfor i in 0..<3 { return i }\n}"
        #expect(errors(source) == [.missingReturn(signature: "f()")])
    }

    @Test func `a loop that breaks out of itself doesn't leave the 'while true' around it`() {
        let source = """
            func main() { print(f()) }
            func f() -> Int {
                while true {
                    for _ in 0..<3 { break }
                }
            }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("0..<same(if stops { break } else { 3 })", [ErrorCode.missingReturn(signature: "f(_: Bool)")]),
        ("0..<3 where if stops { break } else { true }", []),
    ])
    func `a 'break' in a loop's subject leaves the loop around it, and one in its condition the loop itself`(
        subject: String,
        expected: [ErrorCode],
    ) {
        let source = """
            func main() { print(f(true)) }
            func f(_ stops: Bool) -> Int {
                while true {
                    for _ in \(subject) {}
                }
            }
            func same(_ n: Int) -> Int { n }
            """
        #expect(errors(source) == expected)
    }

    @Test func `no run gets past a loop whose subject always leaves the function`() {
        let source = """
            func main() { print(f(true)) }
            func f(_ low: Bool) -> Int {
                for _ in 0..<same(if low { return 1 } else { return 2 }) {}
            }
            func same(_ n: Int) -> Int { n }
            """
        #expect(errors(source) == [])
    }
}
