import Testing
import RayoDiagnostics

/// A struct, and functions that take and give arrays, which the bodies below use.
private let declarations = """
    struct Hit(var damage: Int)
    func sum(_ a: &[2 of Int]) -> Int { 0 }
    func none(_ a: &[0 of Bool]) {}
    func pick(_ a: &[2 of Int]) {}
    func pick(_ a: &[3 of Int]) {}
    func one(_ a: &[2 of Int]) {}
    func made() -> [2 of Int] { .init(repeating: 1) }
    func returned() -> [2 of Bool] { return .init(repeating: true) }
    struct Holder(var hits: [2 of Hit])
    """

struct ArrayTypeTests {
    @Test(arguments: [
        "func f(_ a: &[2 of Int]) -> [2 of Int] { copy a }",
        "func f(_ a: &[0 of Bool]) -> [0 of Bool] { copy a }",
        "func f(_ a: &[2 of [3 of S]]) {}\nstruct S(var a: [4 of Bool], let b: [1 of [0 of Int]])",
        "func f() {\n    var a: [2 of S]\n    let b: [1 of Int]\n}\nstruct S",
    ])
    func `an array type may be a local's, a parameter's, a result's, a field's or an element's`(source: String) {
        #expect(errors("func main() {}\n" + source) == [])
    }

    @Test(arguments: [
        ("func f(_ a: &[2 of Q]) {}", ErrorCode.notAType(name: "Q"), "Q"),
        ("func f(_ a: &[2 of ()]) {}", .voidElement(type: "Void"), "()"),
        ("func f(_ a: &[2 of [1 of Void]]) {}", .voidElement(type: "Void"), "Void"),
        ("func f(_ a: &[9223372036854775808 of Bool]) {}", .arrayTooLarge, "[9223372036854775808 of Bool]"),
        ("func f(_ a: &[1152921504606846976 of Int]) {}", .arrayTooLarge, "[1152921504606846976 of Int]"),
        (
            "func f() {\n    var a: [2 of [576460752303423488 of Int]]\n}",
            .arrayTooLarge, "[2 of [576460752303423488 of Int]]",
        ),
        ("func f(_ a: &[2 of S]) {}\nstruct S(var a: [576460752303423488 of Int])", .arrayTooLarge, "[2 of S]"),
        ("struct S(var a: Int, let b: [1152921504606846976 of Int])", .arrayTooLarge, "[1152921504606846976 of Int]"),
    ])
    func `an array's element type names a type that isn't Void, and its size in bytes fits in an Int`(
        declaration: String, expected: ErrorCode, covered: String,
    ) {
        let source = "func main() {}\n" + declaration

        // The one error is the type's, and it covers what is wrong with it.
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        "func f(_ a: &[18446744073709551615 of S]) {}\nstruct S",
        "func f(_ a: &[18446744073709551615 of [0 of Int]]) {}",
        "func f(_ a: &[2 of [9223372036854775808 of S]]) {}\nstruct S",
        "struct T(var a: [18446744073709551615 of S])\nstruct S",
    ])
    func `an array whose elements take no memory has any count that a UInt holds`(declaration: String) {
        #expect(errors("func main() {}\n" + declaration) == [])
    }

    @Test func `a struct whose fields fit in memory, but not together, is too large, and so is one that holds it`() {
        // `S` takes two fields of 2^62 bytes each, which no Int can count together. `T` holds `S`, and fails with it.
        let source = """
            func main() {}
            struct S(var a: [576460752303423488 of Int], var b: [576460752303423488 of Int])
            struct T(var s: S)
            func f(_ t: &T) {}
            """
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.structTooLarge(name: "S")])
        #expect(coveredText(reported, in: source) == ["S"])
    }

    @Test(arguments: [
        ("struct S(var a: [2 of S])", [ErrorCode.containsItself(name: "S")]),
        ("struct S(var a: [0 of S])", [.containsItself(name: "S")]),
        (
            "struct S(var a: [1 of [2 of T]])\nstruct T(var s: S)",
            [.containsItself(name: "S"), .containsItself(name: "T")],
        ),
    ])
    func `a struct that holds itself through an array, at any depth, contains itself`(
        declarations: String, expected: [ErrorCode],
    ) {
        #expect(errors("func main() {}\n" + declarations) == expected)
    }

    @Test(arguments: [
        (
            "let a = [true, false]\nlet b: [2 of Int] = a",
            ErrorCode.typeMismatch(expected: "[2 of Int]", found: "[2 of Bool]"),
        ),
        ("let a = [Hit(damage: 1)]\nlet b: [1 of Int] = a", .typeMismatch(expected: "[1 of Int]", found: "[1 of Hit]")),
        ("let a = [1, 2]\nlet b: [3 of Int] = a", .typeMismatch(expected: "[3 of Int]", found: "[2 of Int]")),
        ("print([1])", .noMatchingFunction(name: "print", arguments: "[1 of Int]")),
        ("let a = [1] == [1]", .incomparable(op: "==", type: "[1 of Int]")),
        ("let a = [1]\nlet b = a.first", .noSuchMember(type: "[1 of Int]", name: "first")),
    ])
    func `an array type is its count and its element's type, and has no other type`(body: String, expected: ErrorCode) {
        #expect(errors("func main() {\n\(body)\n}\n\(declarations)") == [expected])
    }
}

struct ArrayLiteralTests {
    @Test(arguments: [
        "let a: [2 of Int] = [1, -2]\n_ = sum(&a)",
        "_ = Holder(hits: [Hit(damage: 1), Hit(damage: 2)])",
        "let a: [0 of Bool] = []\nnone(&a)",
        "var a = [[1, 2], [3, 4]]\n_ = consume a\na = [[5, 6], [7, 8]]\n_ = consume a",
        "let h = Hit(damage: 1)\n_ = [consume h, Hit(damage: 2)]",
        "let n = 3\n_ = [1, n]",
        "let a: [3 of Int] = [1, 2, 3]\npick(&a)",
        "let a: [2 of UInt] = [1, 2]\n_ = consume a\nlet b: [1 of [2 of UInt]] = [[3, 4]]\n_ = consume b",
        "_ = [if true { 1 } else { 2 }, 3]",
    ])
    func `an array literal takes its type from its position, or from its elements`(body: String) {
        #expect(errorLines(inMain: body, beside: declarations) == [])
    }

    @Test(arguments: [
        ("let a: [3 of Int] = [1, 2]", "2:21: error[E0261]: a [3 of Int] literal needs 3 elements, found 2"),
        ("_ = sum([1, 2, 3])", "2:9: error[E0261]: a [2 of Int] literal needs 2 elements, found 3"),
        ("var a: [1 of Int]\na = []", "3:5: error[E0261]: a [1 of Int] literal needs 1 element, found 0"),
        ("let a: [2 of Int] = [1, true]", "2:25: error[E0213]: expected Int, found Bool"),
        ("let a = [1, true]", "2:10: error[E0263]: the array literal holds Bool in one element and Int in another"),
        (
            "let a = [Hit(damage: 1), 2]",
            "2:26: error[E0263]: the array literal holds Hit in one element and Int in another",
        ),
        ("let a = [[1], [1, 2]]", "2:15: error[E0261]: a [1 of Int] literal needs 1 element, found 2"),
        ("let a = []", "2:9: error[E0262]: an empty array literal needs a type"),
        ("let a: Int = [1]", "2:14: error[E0213]: expected Int, found [1 of Int]"),
        ("pick([1])", "2:1: error[E0231]: no 'pick' takes the arguments ([1 of Int])"),
    ])
    func `an array literal whose count or elements don't fit its type, or that has no type, is an error`(
        body: String, expected: String,
    ) {
        #expect(errorLines(inMain: body, beside: declarations) == [expected])
    }

    @Test(arguments: [
        ("_ = [nothing()]", 1),
        ("let a = [nothing(), nothing()]", 1),
        ("let a: [1 of Int] = [nothing()]", 1),
        ("[nothing()]", 1),
        ("_ = [[nothing()]]", 1),
        ("_ = [nothing()][0]", 1),
        ("print([nothing()].count)", 1),
        ("for x in [nothing()] {}", 1),
        ("_ = [1, nothing()]", 1),
        ("_ = [unsafe { nothing() }]", 1),
        // So is an element that is an `if` or a `when` whose branches give nothing.
        ("_ = [if c { nothing() } else { nothing() }]", 1),
        ("_ = [if c {} else {}]", 1),
        ("_ = [when m { .on { nothing() } .off { return } }]", 1),
        // Each branch's literal has an error of its own, and an empty one beside it none.
        ("_ = if c { [nothing()] } else { [nothing()] }", 2),
        ("_ = if c { [] } else { [nothing()] }", 1),
        ("_ = when m { .on { [1] } .off { [nothing()] } }", 1),
    ])
    func `no element of a literal is Void, wherever the literal stands`(statement: String, count: Int) {
        let source = "func main() {}\nfunc nothing() {}\nenum Mode { case on, off }\n"
            + "func f(_ c: Bool, _ m: Mode) {\n\(statement)\n}"
        #expect(errors(source) == Array(repeating: .voidElement(type: "Void"), count: count))
    }

    @Test func `the error about a literal's Void elements covers the first of them`() {
        let source = "func main() {\n_ = [1, nothing(), other()]\n}\nfunc nothing() {}\nfunc other() {}"
        #expect(coveredText(diagnostics(source), in: source) == ["nothing()"])
    }

    @Test func `the errors of the elements beside a Void one are reported with it`() {
        #expect(errorLines(inMain: "_ = [nothing(), 9223372036854775808]", beside: "func nothing() {}") == [
            "2:6: error[E0264]: an array's elements can't have type Void",
            "2:17: error[E0217]: the literal doesn't fit in an Int",
        ])
    }

    @Test func `a literal returned from a function needs as many elements as the function's result type`() {
        #expect(errors("func main() {}\nfunc made() -> [2 of Int] { return [1] }") == [
            .arrayLiteralCount(type: "[2 of Int]", needs: 2, found: 1),
        ])
    }

    @Test func `each element is checked, so an error in one still reports the others'`() {
        #expect(errorLines(inMain: "let a = [q, 9223372036854775808]", beside: declarations) == [
            "2:10: error[E0206]: 'q' isn't declared", "2:13: error[E0217]: the literal doesn't fit in an Int",
        ])
    }
}

struct ArrayInitializerTests {
    @Test(arguments: [
        "var a: [3 of Int] = .init(repeating: 0)\n_ = consume a",
        "let a: [2 of UInt] = .init(repeating: 7)\n_ = consume a",
        "let a: [2 of Int] = .init(repeating: 1)\n_ = sum(&a)",
        "let a: [0 of Bool] = .init(repeating: true)\nnone(&a)",
        "var a: [2 of Int] = [1, 2]\n_ = consume a\na = .init(repeating: 3)\n_ = consume a",
        "_ = Holder(hits: .init(repeating: Hit(damage: 1)))",
        "let a: [2 of [2 of Int]] = [.init(repeating: 1), [2, 3]]\n_ = consume a",
        "let a: [2 of [3 of Bool]] = .init(repeating: .init(repeating: true))\n_ = consume a",
        "let n = 3\nlet a: [2 of Int] = .init(repeating: n + 1)\n_ = consume a",
    ])
    func `.init(repeating:) makes the array its position expects`(body: String) {
        #expect(errorLines(inMain: body, beside: declarations) == [])
    }

    @Test(arguments: [
        ("let a = .init(repeating: 0)", "2:9: error[E0267]: the implicit member '.init' needs a type"),
        ("let a: Int = .init(repeating: 0)", "2:14: error[E0257]: implicit members of Int aren't supported"),
        ("let a: Hit = .init(damage: 1)", "2:14: error[E0257]: implicit members of Hit aren't supported"),
        (
            "let a: [2 of Int] = .init(0)",
            "2:27: error[E0228]: expected 'repeating:' before the argument, found no label",
        ),
        (
            "let a: [2 of Int] = .init(al: 0)",
            "2:27: error[E0228]: expected 'repeating:' before the argument, found 'al:'",
        ),
        (
            "let a: [2 of Int] = .init(all: 0)",
            "2:27: error[E0228]: expected 'repeating:' before the argument, found 'all:'",
        ),
        ("let a: [2 of Int] = .init(each: 0)", "2:21: error[E0268]: '.init(each:)' isn't supported"),
        (
            "let a: [2 of Int] = .init(repeating: 0, 1)",
            "2:21: error[E0210]: '.init' takes 1 argument, but the call passes 2",
        ),
        ("let a: [2 of Int] = .init()", "2:21: error[E0210]: '.init' takes 1 argument, but the call passes 0"),
        ("let a: [2 of Int] = .init", "2:21: error[E0269]: '.init' must be called"),
        ("let a: [2 of Int] = .zero", "2:21: error[E0270]: [2 of Int] has no member 'zero'"),
        ("let a: [2 of Int] = .make(repeating: 0)", "2:21: error[E0270]: [2 of Int] has no member 'make'"),
        ("let a: [2 of Int] = .init(repeating: true)", "2:38: error[E0213]: expected Int, found Bool"),
        ("let a: [2 of UInt] = .init(repeating: -1)", "2:39: error[E0217]: the literal doesn't fit in a UInt"),
        ("pick(.init(repeating: 1))", "2:1: error[E0260]: the call fits more than one 'pick'"),
        (
            "one(.init(repeating: 1))",
            "2:5: error[E0286]: lending a value that no local holds isn't supported; put it in a 'let' and lend that",
        ),
        ("print(.init(repeating: 1))", "2:7: error[E0267]: the implicit member '.init' needs a type"),
    ])
    func `.init(repeating:) with no array type, or with the wrong member, label or value, is an error`(
        body: String, expected: String,
    ) {
        #expect(errorLines(inMain: body, beside: declarations) == [expected])
    }
}
