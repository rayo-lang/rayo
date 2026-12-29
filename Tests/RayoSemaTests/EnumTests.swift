@testable import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// Patterns that fail in a match over an `E` of the cases `off`, `on(n: Int)`, `flag(Bool)` and `pair(Int, Int)`, each
/// with the errors it reports. The type written here spares the compiler from inferring it from every row.
private let failedPatterns: [(pattern: String, expected: [ErrorCode])] = [
    (".zz(x)", [.invalidPattern(type: "E")]),
    (".on(wrong: x)", [.invalidPattern(type: "E")]),
    (".pair(.zz, x)", [.invalidPattern(type: "Int")]),
    (".pair(x, .zz)", [.invalidPattern(type: "Int")]),
    (".pair(.zz(x), .yy)", [.invalidPattern(type: "Int"), .invalidPattern(type: "Int")]),
    (".pair(x, x)", [.alreadyDeclared(name: "x")]),
    (".on(x), .zz", [.invalidPattern(type: "E")]),
    (".zz, .yy(x)", [.invalidPattern(type: "E"), .invalidPattern(type: "E")]),
    (".on(x), .flag(x)", [.differentBindings]),
    (".on(x), .on(y)", [.differentBindings]),
    (".on(&x)", [.invalidPattern(type: "Int")]),
    (".on(mutable x)", [.invalidPattern(type: "Int")]),
    (".on(consume x)", [.invalidPattern(type: "Int")]),
    (".on(copy x)", [.invalidPattern(type: "Int")]),
    (".on(-x)", [.invalidPattern(type: "Int")]),
    (".on([x])", [.invalidPattern(type: "Int")]),
    ("on(x)", [.invalidPattern(type: "E")]),
    (".pair(on(x), _)", [.invalidPattern(type: "Int")]),
    ("x", [.invalidPattern(type: "E")]),
]

/// The error at a value of a payload labeled `_`, as an error line shows it after its place.
private let labeledUnderscore =
    "error[E0459]: a value of a case can't have the label '_'; leave the label out"

struct EnumTests {
    @Test func `a duplicate payload label highlights the second label`() {
        let source = "enum E { case pair(x: Int, x: Bool) }"
        let issues = diagnostics(source)

        #expect(issues.map(\.code) == [.alreadyDeclared(name: "x")])
        #expect(coveredText(issues, in: source) == ["x"])
        #expect(issues.first?.range?.start.column == 28)
    }

    @Test(arguments: [
        ("a(_: Int)", ["1:17: \(labeledUnderscore)"]),
        ("a(_: Int, _: Bool)", ["1:17: \(labeledUnderscore)", "1:25: \(labeledUnderscore)"]),
        ("a(_: Int), b(n: Int, _: Int)", ["1:17: \(labeledUnderscore)", "1:36: \(labeledUnderscore)"]),
        // What is wrong with the rest of the payload is still reported.
        ("a(_: Nope)", ["1:17: \(labeledUnderscore)", "1:20: error[E0205]: 'Nope' isn't a type"]),
        (
            "a(n: Int, _: Int, n: Int)",
            ["1:25: \(labeledUnderscore)", "1:33: error[E0207]: 'n' is already declared"]
        ),
    ])
    func `each value of a payload labeled '_' is reported once, at its label`(
        cases: borrowing String,
        expected: borrowing [String],
    ) {
        #expect(diagnostics("enum E { case \(cases) }").map(\.description) == copy expected)
    }

    @Test(arguments: [
        "let e = E.a(1); _ = e",
        "let e = E.a(_: 1); _ = e",
        "let e: E = .a(1); _ = e",
        "let e: E = .a(_: 1); _ = e",
        "_ = E.pair(n: 1, 2)",
        "let e = E.off; when &e { .a(x) { print(x) } .pair(_, y) { print(y) } .off {} }",
        "let e = E.off; when &e { .a(_: x) { print(x) } .pair(n: 1, _: y) { print(y) } else {} }",
        "let h = Holder(e: .a(1)); when &h.e { .a {} else {} }",
        "take(.a(1)); take(.a(_: 1))",
    ])
    func `a use of a case with a value labeled '_' reports nothing more`(use: borrowing String) {
        let source = """
            enum E { case off, a(_: Int), pair(n: Int, _: Int) }
            struct Holder(var e: E)
            func take(_ e: E) { when &e { .a(n) { print(n) } else {} } }
            func main() { \(copy use) }
            """
        #expect(diagnostics(source).map(\.description) == [
            "1:22: \(labeledUnderscore)", "1:44: \(labeledUnderscore)",
        ])
    }

    @Test func `a nested match can borrow or copy a mutable payload but cannot consume it`() {
        let source = """
            enum Inner { case n(Int) }
            enum Outer { case item(Inner) }
            func f(_ e: mutable &Outer) {
                when mutable e { .item(i) { when i { .n(x) { _ = x } } } }
            }
            """
        let marks = PlaceMarks("i", mayMove: false, mayLend: true, mayLendForChange: true)
        #expect(errors(source) == [.bareEnumSubject(marks: marks)])
    }

    @Test func `a match whose arms all leave has no result type to infer`() {
        let source = """
            enum E { case a, b }
            func f(_ e: E) {
                let x = when e { .a { return } .b { return } }
                _ = x
            }
            """
        #expect(errors(source) == [.matchLeavesEveryArm])
    }

    // Each program holds matches where a run gets past some and not others, one inside or beside the other.
    @Test(arguments: [
        ("let x = when e { .a { when e { .a { return } .b { return } } } .b { 1 } }", []),
        ("let x = when e { .a { when e { .a { return } .b { 2 } } } .b { 1 } }", []),
        ("let x = if when e { .a { true } .b { return } } { 1 } else { return }", []),
        (
            "let x = when e { .a { when e { .a { return } .b { return } } } .b { return } }",
            [ErrorCode.matchLeavesEveryArm],
        ),
        (
            "let x = when when e { .a { return } .b { return } } { .a { 1 } .b { 2 } }",
            [.matchLeavesEveryArm],
        ),
    ])
    func `an arm that a nested match leaves gives no value, and only that one`(
        statement: String,
        expected: [ErrorCode],
    ) {
        let source = "enum E { case a, b }\nfunc f(_ e: E) {\n\(statement)\n_ = copy x\n}"
        #expect(errors(source) == expected)
    }

    @Test(arguments: [
        "print(when &e { .a { return } .b { return } })",
        "pick(when &e { .a { return } .b { return } })",
        "pick(when &e { .a { return } .b { return } }, by: 2)",
        "_ = 1 + when &e { .a { return } .b { return } }",
    ])
    func `a match whose arms all leave fits no overload, and is the only error where one is picked`(
        statement: borrowing String,
    ) {
        let source = """
            enum E { case a, b }
            func pick() {}
            func pick(_ value: Int) {}
            func pick(_ value: Int, by step: Int) {}
            func f(_ e: &E) { \(copy statement) }
            """
        #expect(errors(source) == [.matchLeavesEveryArm])
    }

    @Test func `the first arm that fixes a type gives it to every arm, whichever arms fail it`() {
        let source = """
            enum E { case a, b, c }
            func f(_ e: &E, _ byte: UInt8) {
                let x = when &e { .a { 1 } .b { byte } .c { true } }
                _ = x
            }
            """
        let issues = diagnostics(source)

        // The literal takes the byte's type, so only the last arm differs.
        let first = TypeName.named("UInt8")
        #expect(issues.map(\.code) == [.armTypesDiffer(first: first, second: .named("Bool"))])
        #expect(coveredText(issues, in: source) == ["true"])
    }

    // Where another branch of an outer expression gives a type, a nested one's branches must have it, so the outer is
    // named. A nested one that alone gives the type is named itself.
    @Test(arguments: [
        ("when &e { .a { 1 } .b { true } }", "'when' gives Bool in one arm and Int in another"),
        ("when &e { .a { 1 } .b { } }", "'when' gives Void in one arm and Int in another"),
        ("when &e { .a { 1 } .b { if c { 2 } else { c } } }", "'when' gives Int in one arm and Bool in another"),
        ("if c { 1 } else { when &e { .a { 2 } .b { c } } }", "'if' gives Int in one branch and Bool in another"),
        ("if c { return } else { when &e { .a { 2 } .b { c } } }", "'when' gives Bool in one arm and Int in another"),
        ("when &e { .a { if c { 1 } else { c } } .b { return } }", "'if' gives Bool in one branch and Int in another"),
    ])
    func `an error for differing types names the expression that chooses among them`(
        value: borrowing String,
        message: borrowing String,
    ) {
        let source = "enum E { case a, b }\nfunc f(_ e: &E, _ c: Bool) { let x = \(copy value); _ = x }"
        #expect(errors(source).map(\.message) == ["the \(copy message)"])
    }

    @Test(arguments: [
        ("_ e: &E", "e", "'copy e' or '&e'"),
        ("_ e: mutable &E", "e", "'copy e', '&e' or 'mutable e'"),
        ("_ e: E", "e", "'consume e', 'copy e', '&e' or 'mutable e'"),
        ("_ a: mutable &[2 of E]", "a[0]", "'copy a[0]', '&a[0]' or 'mutable a[0]'"),
        ("_ b: mutable &Box", "b.e", "'copy b.e' or '&b.e'"),
    ])
    func `a bare match suggests only marks the subject accepts`(
        parameter: consuming String,
        subject: consuming String,
        marks: consuming String,
    ) {
        let source = """
            enum E { case on(Int), off }
            struct Box(let e: E)
            func f(\(parameter)) { when \(subject) { .on(_) {} .off {} } }
            """
        #expect(errors(source).map(\.message) == ["write \(marks) as the subject of 'when'"])
    }

    @Test func `repeated names are invalid even in a later alternative`() {
        let source = """
            enum E { case one(Int), pair(Int, Int) }
            func f(_ e: &E) { when &e { .one(x), .pair(x, x) { _ = x } } }
            """
        #expect(errors(source) == [.alreadyDeclared(name: "x")])
    }

    @Test func `a struct subject needs an enum diagnostic even when written bare`() {
        let source = "struct S(let n: Int)\nfunc f(_ s: &S) { when s { else {} } }"
        #expect(errors(source) == [.requiresEnum])
    }

    @Test(arguments: [
        "if flag { e } else { copy e }",
        "when flagValue { .a { copy e } .b { e } }",
    ])
    func `each branch of a match subject needs its own ownership mark`(subject: consuming String) {
        let source = """
            enum E { case on(Int), off }
            enum Flag { case a, b }
            func f(_ e: &E, _ flag: Bool, _ flagValue: Flag) {
                when (\(subject)) { .on(n) { _ = n } .off {} }
            }
            """
        let issues = diagnostics(source)
        let marks = PlaceMarks("e", mayMove: false, mayLend: false)
        #expect(issues.map(\.code) == [.bareEnumSubject(marks: marks)])
        #expect(coveredText(issues, in: source) == ["e"])
    }

    @Test func `a grouped arm reports a body error only once`() {
        let source = """
            enum E { case a(Int), b(Int) }
            func f(_ e: &E) { when &e { .a(n), .b(n) { _ = n; _ = missing } } }
            """
        #expect(errors(source) == [.notDeclared(name: "missing")])
    }

    @Test func `a wrong result in one arm does not hide errors in later arms`() {
        let source = """
            enum E { case a, b, c }
            func f(_ e: E) -> Int { when e { .a { true } .b { 1 } .c { false } } }
            """
        let issues = diagnostics(source)
        let mismatch = ErrorCode.typeMismatch(expected: "Int", found: "Bool")
        #expect(issues.map(\.code) == [mismatch, mismatch])
        #expect(coveredText(issues, in: source) == ["true", "false"])
    }

    @Test func `a pattern that fails hides no error in its own arm or a later one`() {
        let source = """
            enum E { case a, b }
            func f(_ e: &E) {
                when &e {
                    .zz { nope3() }
                    .b { nope4() }
                }
            }
            """
        let issues = diagnostics(source)
        #expect(issues.map(\.code) == [
            .invalidPattern(type: "E"), .notDeclared(name: "nope3"), .notDeclared(name: "nope4"),
        ])
        #expect(coveredText(issues, in: source) == [".zz", "nope3", "nope4"])
    }

    @Test(arguments: [
        ("missing", ErrorCode.notDeclared(name: "missing")),
        ("1", .requiresEnum),
    ])
    func `a subject that fails hides no error in a guard or a body, and the names in the patterns aren't reported`(
        subject: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let source = """
            func f() {
                when \(subject) {
                    .a(x) where x > nope1 { nope2(x) }
                    .b(.c(y), 1) { _ = y; nope3() }
                    else { nope4() }
                }
            }
            """
        #expect(errors(source) == [copy expected] + (1...4).map { .notDeclared(name: "nope\($0)") })
    }

    @Test(arguments: [
        (".on()", [ErrorCode.emptyCasePattern]),
        (".off()", [.emptyCasePattern]),
        (".held(.on())", [.emptyCasePattern]),
        // A list that names some values, but not as many as the case has, matches nothing.
        (".pair(_)", [.invalidPattern(type: "E")]),
        (".off(_)", [.invalidPattern(type: "E")]),
    ])
    func `a pattern with an empty payload list has that error alone`(pattern: String, expected: [ErrorCode]) {
        let source = """
            enum F { case on(Int) }
            enum E { case off, on(Int), pair(Int, Int), held(F) }
            func f(_ e: &E) { when &e { \(pattern) {} else {} } }
            """
        #expect(errors(source) == expected)
    }

    @Test(arguments: failedPatterns)
    func `a name that a failed pattern binds is reported by no use of it`(
        pattern: borrowing String,
        expected: borrowing [ErrorCode],
    ) {
        let source = """
            enum E { case off, on(n: Int), flag(Bool), pair(Int, Int) }
            func f(_ e: &E) {
                when &e {
                    \(pattern) where x == 1 { _ = x }
                    else {}
                }
            }
            """
        #expect(errors(source) == copy expected)
    }

    @Test func `a guard that fails hides no error in its arm's body, whose names keep their types`() {
        let source = """
            enum E { case on(Int), off }
            func f(_ e: &E) {
                when &e {
                    .on(n) where nope1 { let b: Bool = n; _ = b }
                    else { nope2() }
                }
            }
            """
        #expect(errors(source) == [
            .notDeclared(name: "nope1"), .typeMismatch(expected: "Bool", found: "Int"), .notDeclared(name: "nope2"),
        ])
    }

    @Test func `a name that can't be declared hides no error in the arm that binds it`() {
        let source = """
            enum E { case on(Int, Int), off }
            func f(_ e: &E, _ n: Int) {
                when &e {
                    .on(n, m) { _ = n; _ = m; nope1() }
                    .off { nope2() }
                }
            }
            """
        #expect(errors(source) == [
            .alreadyDeclared(name: "n"), .notDeclared(name: "nope1"), .notDeclared(name: "nope2"),
        ])
    }

    @Test(arguments: [
        ("&e", ".pair(.zz, n)", [ErrorCode.invalidPattern(type: "Int")]),
        ("&e", ".zz(n)", [.invalidPattern(type: "E")]),
        ("&e", ".on(n), .zz(n)", [.invalidPattern(type: "E")]),
        ("nope", ".on(n)", [.notDeclared(name: "nope")]),
    ])
    func `a payload name that a local already has is reported once, whatever else of the match fails`(
        subject: borrowing String,
        pattern: borrowing String,
        others: borrowing [ErrorCode],
    ) {
        let source = """
            enum E { case off, on(Int), pair(Int, Int) }
            func f(_ e: &E, _ n: Int) {
                when \(subject) {
                    \(pattern) { _ = n }
                    else {}
                }
            }
            """
        let reported = errors(source)
        #expect(reported.filter { $0 == .alreadyDeclared(name: "n") }.count == 1)
        #expect(reported.filter { $0 != .alreadyDeclared(name: "n") } == copy others)
    }

    @Test(arguments: [("&e", []), ("nope", [ErrorCode.notDeclared(name: "nope")])])
    func `every repeat of a name in a payload is reported, whether or not the subject failed`(
        subject: borrowing String,
        others: borrowing [ErrorCode],
    ) {
        let source = """
            enum E { case off, four(Int, Int, Int, Int) }
            func f(_ e: &E) { when \(subject) { .four(x, x, y, y) {} else {} } }
            """
        #expect(errors(source) == (copy others) + [.alreadyDeclared(name: "x"), .alreadyDeclared(name: "y")])
    }

    @Test(arguments: ["red", "on(red)"])
    func `a name that a pattern can't bind is free for a local of the arm's body`(pattern: borrowing String) {
        let source = """
            enum E { case on(Int), blue }
            func f(_ e: &E) { when &e { \(pattern) { let red = 5; _ = red } .blue {} } }
            """
        #expect(errors(source) == [.invalidPattern(type: "E")])
    }

    @Test(arguments: [
        (".on(n) {}", ErrorCode.alreadyDeclared(name: "n")),
        (".on(x), .flag(x) {}", .differentBindings),
    ])
    func `the cases left out are reported where only the names of a pattern failed`(
        arm: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let source = """
            enum E { case off, on(Int), flag(Bool) }
            func f(_ e: &E, _ n: Int) { when &e { \(arm) } }
            """
        let missing = expected == .differentBindings ? ".off" : ".off, .flag"
        #expect(errors(source) == [.missingCases(cases: missing), copy expected])
    }

    @Test(arguments: [
        ("&e", ".on(n) where nope", ErrorCode.notDeclared(name: "nope")),
        ("&e", ".zz(n)", .invalidPattern(type: "E")),
        ("nope", ".on(n)", .notDeclared(name: "nope")),
    ])
    func `an arm that fails before its body hides no error in the value the body ends in`(
        subject: borrowing String,
        pattern: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let source = """
            enum E { case off, on(Int) }
            func f(_ e: &E) {
                let v = when \(subject) { \(pattern) { 9223372036854775808 } else { 1 } }
                _ = v
            }
            """
        #expect(errors(source) == [copy expected, .literalDoesntFit(type: "Int")])
    }

    // Names bind only inside a payload, so the name at a pattern's top level is still the local.
    @Test(arguments: ["n", "&n"])
    func `a local named at a pattern's top level keeps its type in the arm`(pattern: borrowing String) {
        let source = """
            enum E { case on(Int), off }
            func f(_ e: &E, _ n: Int) {
                when &e {
                    \(pattern) { let b: Bool = n; _ = b }
                    else {}
                }
            }
            """
        #expect(errors(source) == [
            .invalidPattern(type: "E"), .typeMismatch(expected: "Bool", found: "Int"),
        ])
    }

    @Test func `a field named at a pattern's top level keeps its type in the arm`() {
        let source = """
            enum E { case on(Int), off }
            struct S(let n: Int) {
                func f(_ e: &E) { when &e { n { let b: Bool = n; _ = b } else {} } }
            }
            """
        #expect(errors(source) == [
            .invalidPattern(type: "E"), .typeMismatch(expected: "Bool", found: "Int"),
        ])
    }

    @Test func `a field that a pattern names hides no error where a static function can't reach it`() {
        let source = """
            enum E { case on(Int), off }
            struct S(let n: Int) {
                static func f(_ e: &E) { when &e { n { _ = n } else {} } }
            }
            """
        #expect(errors(source) == [
            .invalidPattern(type: "E"), .instanceMemberInStaticBody(name: "n", type: .named("S")),
        ])
    }

    @Test func `an arm that fails hides no error in the values of the others, or a case that none covers`() {
        let source = """
            enum E { case a, b, c }
            func f(_ e: &E) {
                let x = when &e {
                    .a { nope() }
                    .b { 9223372036854775808 }
                }
                _ = x
            }
            """
        #expect(errors(source) == [
            .missingCases(cases: ".c"), .notDeclared(name: "nope"),
            .literalDoesntFit(type: "Int"),
        ])
    }

    @Test func `cases are taken as covered where a pattern failed, since it may have been theirs`() {
        let source = """
            enum E { case a, b }
            func f(_ e: &E) { when &e { .a {} .bb {} } }
            """
        #expect(errors(source) == [.invalidPattern(type: "E")])
    }

    @Test func `an expected enum result resolves implicit cases in each arm`() {
        let source = """
            enum Mode { case start, stop }
            enum Action { case set(Int), clear }
            func choose(_ m: Mode) -> Action {
                when m { .start { .set(1) } .stop { .clear } }
            }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: ["==", "!="])
    func `two payload enum variables cannot compare by tag alone`(op: consuming String) {
        let source = """
            enum Result { case pending, done(Int) }
            func same(_ a: &Result, _ b: &Result) -> Bool { a \(op) b }
            """
        let expected = ErrorCode.incomparable(op: consume op, type: "Result")
        #expect(errors(source) == [expected])
    }

    @Test func `missing cases point to the subject in declaration order`() {
        let source = """
            enum State { case waiting, active(Int), paused, done }
            func f(_ state: &State) {
                when &state {
                    .active(n) where n > 0 {}
                    .done {}
                }
            }
            """
        let issues = diagnostics(source)
        #expect(issues.map(\.code) == [.missingCases(cases: ".waiting, .active, .paused")])
        #expect(coveredText(issues, in: source) == ["&state"])
    }

    @Test func `a binding does not leak into the next arm`() {
        let source = """
            enum E { case value(Int), empty }
            func f(_ e: &E) -> Int { when &e { .value(x) { x } .empty { x } } }
            """
        #expect(errors(source) == [.notDeclared(name: "x")])
    }

    @Test func `negative payload patterns include the smallest signed byte`() {
        let source = """
            enum E { case byte(Int8) }
            func f(_ e: &E) { when &e { .byte(-128) {} .byte(-1) {} else {} } }
            """
        #expect(errors(source) == [])
    }

    @Test func `parentheses preserve payload patterns and their bindings`() {
        let source = """
            enum E { case pair(Int, Int) }
            func f(_ e: &E) {
                when &e { ((.pair((-1), (x)))) { _ = x } else {} }
            }
            """
        #expect(errors(source) == [])
    }

    @Test func `one missing byte literal leaves a case uncovered`() {
        let patterns = (0...255).map { ".byte(\($0)) {}" }
        let header = "enum E { case byte(UInt8) }\nfunc f(_ e: &E) { when &e { "
        let complete = header + patterns.joined(separator: " ") + " } }"
        let incomplete = header + patterns.dropLast().joined(separator: " ") + " } }"
        #expect(errors(complete) == [])
        #expect(errors(incomplete) == [.missingCases(cases: ".byte")])
    }

    @Test func `a match expression checks every byte result against its return type`() {
        let arms = (0...255).map { ".byte(\($0)) { \(255 - $0) }" }.joined(separator: " ")
        let source = "enum E { case byte(UInt8) }\nfunc f(_ e: &E) -> UInt8 { when &e { \(arms) } }"
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("enum Empty {}", ErrorCode.unsupportedEmptyEnum),
        ("enum Empty { func value() -> Int { 1 } }", .unsupportedEmptyEnum),
        ("enum E { case a, a }", .alreadyDeclared(name: "a")),
        ("enum E { case a(n: Int, n: Bool) }", .alreadyDeclared(name: "n")),
        ("enum E { case a(Void) }", .voidField(name: "a", type: "Void")),
        ("enum E { case a(E) }", .containsItself(name: "E")),
        ("enum E { case a([2 of E]) }", .containsItself(name: "E")),
        ("func f() { when 1 { else {} } }", .requiresEnum),
    ])
    func `invalid enums and subjects report the exact cause`(source: consuming String, expected: consuming ErrorCode) {
        let actual = errors(consume source)
        let wanted = [consume expected]
        #expect(actual == wanted)
    }

    @Test(arguments: [
        ("enum A { case end, step(B) }\nenum B { case step(A) }", ["A", "B"]),
        ("struct A(let children: [2 of B])\nenum B { case leaf, node(A) }", ["A", "B"]),
    ])
    func `an enum can't hold itself through another enum, or through an array in a struct`(
        source: borrowing String,
        names: borrowing [String],
    ) {
        #expect(errors(source) == names.map { .containsItself(name: $0) })
    }

    @Test(arguments: [
        (
            "when s { .off {} .on(_) {} }",
            ErrorCode.bareEnumSubject(marks: PlaceMarks("s", mayMove: true, mayLend: true)),
        ),
        ("when mutable s { .off {} .on(_) {} }", .mutableOfLet(name: "s")),
        (
            "when &s { .on(x) where if true { let x = 1; x == 1 } else { false } { print(x) } else {} }",
            .alreadyDeclared(name: "x"),
        ),
        ("when &s { .on(x) where x > 0 { let x = 1; print(x) } else {} }", .alreadyDeclared(name: "x")),
        ("when &s { .on(s) { print(s) } else {} }", .alreadyDeclared(name: "s")),
        ("when consume s { .off {} .on(x) { x = 2 } }", .reassignedPart(name: "x")),
    ])
    func `a match of a 'let' reports a mark that a 'let' can't take, a name taken twice and a change of a payload`(
        match: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let source = "enum Mode { case off, on(Int) }\nfunc main() {\n    let s = Mode.on(1)\n    \(match)\n}"
        #expect(errors(source) == [copy expected])
    }

    @Test(arguments: ["&s", "mutable s", "consume s"])
    func `a guard can't lend its payload for change, whatever the match does with its subject`(
        subject: borrowing String,
    ) {
        let source = """
            enum E { case n(Int) }
            func test(_ n: mutable &Int) -> Bool { n += 1; return true }
            func main() {
                var s = E.n(1)
                when \(subject) { .n(x) where test(mutable x) { print(x) } else {} }
            }
            """
        #expect(errors(source) == [.mutableOfReferenceLet(name: "x")])
    }

    @Test(arguments: [
        ("shared", ErrorCode.changeOfBorrowedParameter(name: "shared", type: "Mode")),
        ("lamp.mode", .changeOfLetField(field: "mode")),
        ("modes[0]", .mutableOfLet(name: "modes")),
        ("borrowed", .mutableOfReferenceLet(name: "borrowed")),
        ("made()", .assignToTemporary(temporary: "made()")),
    ])
    func `a match can't take a read-only place or a call's result for change`(
        subject: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let source = """
            enum Mode { case off, on(Int) }
            struct Lamp(let mode: Mode)
            func made() -> Mode { .on(1) }
            func f(_ shared: &Mode, _ lamp: mutable &Lamp) {
                let modes: [2 of Mode] = [.off, .on(1)]
                ref let borrowed = &modes[1]
                when mutable \(copy subject) { .on(n) { n = 2 } .off {} }
            }
            """
        #expect(errors(source) == [copy expected])
    }

    @Test(
        arguments: ["h.damage = 2", "h.damage += 1", "h = Hit(damage: 2)"],
        [
            ("mutable &Event", ErrorCode.changeThroughSharedSubject(name: "h", place: "e")),
            ("&Event", .changeOfSharedPart(name: "h", place: "e")),
        ],
    )
    func `a payload can't change under a match that only borrows its subject`(
        change: String,
        parameter: (type: String, expected: ErrorCode),
    ) {
        let source = """
            struct Hit(var damage: Int)
            enum Event { case hit(Hit), none }
            func f(_ e: \(parameter.type)) { when &e { .hit(h) { \(change) } .none {} } }
            """
        #expect(errors(source) == [parameter.expected])
    }

    @Test(arguments: ["consume h", "copy h", "Hit(damage: 1)"])
    func `a case takes a payload that is moved, copied or made in place, as a struct takes a field`(
        payload: borrowing String,
    ) {
        #expect(errors(making("Event.hit(\(copy payload))", as: "Event")) == [])
        #expect(errors(making("Box(hit: \(copy payload))", as: "Box")) == [])
    }

    @Test(arguments: [
        ("Event.hit(h)", "Event", "Event.hit"),
        (".hit(h)", "Event", "hit"),
        ("Box(hit: h)", "Box", "Box"),
    ])
    func `a place given bare to a case is reported as one given to a struct is`(
        value: borrowing String,
        type: borrowing String,
        callee: borrowing String,
    ) {
        #expect(errors(making(value, as: type)).map(\.message) == [
            "'\(copy callee)' takes a Hit; write 'consume h' or 'copy h'",
        ])
    }

    /// A program whose `f` makes `value`, of the type `type`, from the `Hit` that `h` owns.
    private func making(_ value: borrowing String, as type: borrowing String) -> String {
        """
        struct Hit(var damage: Int)
        struct Box(var hit: Hit)
        enum Event { case hit(Hit), none }
        func f(_ h: Hit) { let made: \(copy type) = \(copy value); _ = consume made }
        """
    }

    @Test(arguments: [
        ("E.off()", ErrorCode.calledEmptyCase(name: "off")),
        (".off()", .calledEmptyCase(name: "off")),
        ("E.on(1)", .argumentLabel(expected: .label("n"), found: .none)),
        (".on(wrong: 1)", .argumentLabel(expected: .label("n"), found: .label("wrong"))),
        (".on(n: true)", .typeMismatch(expected: "Int", found: "Bool")),
        ("E.on(n: true)", .typeMismatch(expected: "Int", found: "Bool")),
        (".unknown", .noSuchMember(type: "E", name: "unknown")),
    ])
    func `case constructors check names labels and payload types`(
        value: consuming String,
        expected: consuming ErrorCode,
    ) {
        let source = "enum E { case off, on(n: Int) }\nfunc f() -> E { \(value) }"
        let wanted = [consume expected]
        #expect(errors(source) == wanted)
    }

    // The place gives the case its type even where it can't change.
    @Test(arguments: [
        ("shared = .off", ErrorCode.changeOfBorrowedParameter(name: "shared", type: "Mode")),
        ("lamp.mode = .on(2)", .changeOfLetField(field: "mode")),
        ("modes[0] = .off", .changeOfPartOfLet(name: "modes")),
        ("when consume slot { .holds(m) { m = .off } }", .reassignedPart(name: "m")),
        ("shared = if flag { .off } else { .on(1) }", .changeOfBorrowedParameter(name: "shared", type: "Mode")),
    ])
    func `a case given to a place that can't change reports the place alone`(
        statement: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        #expect(errors(assigning(statement)) == [copy expected])
    }

    @Test func `a plain method that assigns a case to 'self' reports 'self' alone`() {
        #expect(errors("enum Mode { case off, on\nfunc stop() { self = .off } }") == [.changeOfSelfInPlainMethod])
    }

    @Test(arguments: [
        ("shared = .dim", ErrorCode.noSuchMember(type: "Mode", name: "dim")),
        ("shared = .on(true)", .typeMismatch(expected: "Int", found: "Bool")),
        ("shared = .on(missing)", .notDeclared(name: "missing")),
        ("shared = 1", .typeMismatch(expected: "Mode", found: "Int")),
    ])
    func `a mistake in a value is reported beside the place that can't take it`(
        statement: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        let refused = ErrorCode.changeOfBorrowedParameter(name: "shared", type: "Mode")
        #expect(errors(assigning(statement)) == [refused, copy expected])
    }

    /// A program whose `f` runs `statement` beside places that can't change.
    private func assigning(_ statement: borrowing String) -> String {
        """
        enum Mode { case off, on(Int) }
        enum Slot { case holds(Mode) }
        struct Lamp(let mode: Mode)
        func f(_ shared: &Mode, _ lamp: Lamp, _ slot: Slot, _ flag: Bool) {
            let modes: [2 of Mode] = [.off, .on(1)]
            \(copy statement)
        }
        """
    }

    @Test(arguments: [
        "enum E { case idle, other\nstatic func f() -> E { idle() } }",
        "enum E { case idle, other\nfunc f() -> E { idle() } }",
        "enum E { case idle, other\nstatic func idle(x: Int) -> Int { x } }\nfunc f() -> E { E.idle() }",
        "enum E { case idle, other\nstatic func idle(x: Int) -> Int { x }\nstatic func f() -> E { idle() } }",
        "func idle(x: Int) -> Int { x }\nenum E { case idle, other\nstatic func f() -> E { idle() } }",
    ])
    func `a call of a case without a payload is reported wherever it is written`(source: borrowing String) {
        #expect(errors(source) == [.calledEmptyCase(name: "idle")])
    }

    @Test(arguments: [
        "enum E { case idle, other\nstatic func idle(x: Int) -> Int { x } }\nfunc f() -> Int { E.idle(x: 1) }",
        "enum E { case idle, other\nstatic func idle(x: Int) -> Int { x }\nstatic func f() -> Int { idle(x: 1) } }",
        "func idle() -> Int { 1 }\nenum E { case idle, other\nstatic func f() -> Int { idle() } }",
        "enum E { case hit(Int), other\nstatic func hit(x: Int) -> E { hit(x) } }\nfunc f() -> E { E.hit(x: 1) }",
    ])
    func `a call finds the functions that share the name of a case`(source: borrowing String) {
        #expect(errors(source) == [])
    }

    @Test func `a bare call of an empty case's name reaches the module's type of the name`() {
        let source = "enum E { case hit, other\nstatic func f() -> hit { hit(x: 1) } }\nstruct hit(var x: Int)"
        #expect(errors(source) == [])
    }

    @Test func `a call that no function of an empty case's name takes is reported with its arguments`() {
        let source = """
            enum E {
                case idle, other
                static func idle(x: Int) -> Int { x }
                static func idle(y: Int) -> Int { y }
            }
            func f() -> Int { E.idle(true) }
            """
        #expect(errors(source) == [.noMatchingFunction(name: "E.idle", arguments: "Bool")])
    }

    @Test(arguments: [
        (".unknown", ErrorCode.invalidPattern(type: "E")),
        ("Other.off", .invalidPattern(type: "E")),
        (".on(wrong: _)", .invalidPattern(type: "E")),
        (".on(_, _)", .invalidPattern(type: "E")),
        (".off(_)", .invalidPattern(type: "E")),
        (".on(.off)", .invalidPattern(type: "Int")),
        (".on(-x)", .invalidPattern(type: "Int")),
        (".on(-(1 + 2))", .invalidPattern(type: "Int")),
        (".pair(x, x)", .alreadyDeclared(name: "x")),
        (".on(x), .flag(x)", .differentBindings),
        (".on(x), .on(y)", .differentBindings),
        (".off, .on(x)", .differentBindings),
        (".on(x) where x", .typeMismatch(expected: "Bool", found: "Int")),
    ])
    func `patterns check the case payload bindings and guard`(
        pattern: consuming String,
        expected: consuming ErrorCode,
    ) {
        let source = """
            enum Other { case off }
            enum E { case off, on(n: Int), flag(Bool), pair(Int, Int) }
            func f(_ e: &E) { when &e { \(pattern) {} else {} } }
            """
        let wanted = [consume expected]
        #expect(errors(source) == wanted)
    }

    @Test(arguments: Array(0...15))
    func `only all four boolean pairs cover the case`(mask: consuming Int) {
        let pairs = ["false, false", "false, true", "true, false", "true, true"]
        let arms = pairs.indices.filter { mask & (1 << $0) != 0 }.map { ".pair(\(pairs[$0])) {}" }
        let source = """
            enum E { case pair(Bool, Bool), empty }
            func f(_ e: &E) { when &e { .empty {} \(arms.joined(separator: " ")) } }
            """
        let expected: [ErrorCode] = mask == 15 ? [] : [.missingCases(cases: ".pair")]
        #expect(errors(source) == expected)
    }

    @Test(arguments: [
        (".off {} .pair(_, true) {} .pair(true, _) {} .pair(false, false) {}", [ErrorCode]()),
        (".off {} .pair(true, _) {} .pair(_, false) {}", [.missingCases(cases: ".pair")]),
        (".pair {}", [.missingCases(cases: ".off")]),
        (".pair where true {} .off where false {}", [.missingCases(cases: ".off, .pair")]),
        (".pair(false, _) {} .pair(false, _) {} .off {}", [.missingCases(cases: ".pair")]),
        ("E.off, E.pair {}", []),
        ("else {}", []),
    ])
    func `coverage combines wildcards and excludes guarded arms`(
        arms: consuming String,
        expected: consuming [ErrorCode],
    ) {
        let source = "enum E { case off, pair(Bool, Bool) }\nfunc f(_ e: &E) { when &e { \(arms) } }"
        let wanted = consume expected
        #expect(errors(source) == wanted)
    }

    @Test func `a case whose payload has far more values than any program's is checked for coverage`() {
        // The first value takes a pattern of its own, and the last one leaves a value uncovered in the second match.
        let count = 1_000
        let types = Array(repeating: "Bool", count: count).joined(separator: ", ")
        let wildcards = Array(repeating: "_", count: count - 1).joined(separator: ", ")
        let source = """
            enum E { case wide(\(types)) }
            func f(_ e: &E) { when &e { .wide(true, \(wildcards)) {} .wide(false, \(wildcards)) {} } }
            func g(_ e: &E) { when &e { .wide(\(wildcards), true) {} } }
            """
        #expect(errors(source) == [.missingCases(cases: ".wide")])
    }

    @Test(arguments: [
        (1, ScalarType.uint8), (256, .uint8), (257, .uint16), (65536, .uint16), (65537, .uint32),
        (4294967296, .uint32), (4294967297, .uint64),
    ])
    func `the tag fits the highest zero based index`(count: consuming Int, expected: consuming ScalarType) {
        let wanted = consume expected
        #expect(EnumType.tagType(forCount: count) == wanted)
    }

    @Test func `nested cases and complementary boolean literals together cover a payload`() {
        let source = """
            enum Flag { case off, on(Bool) }
            enum Event { case flag(Flag), stop }
            func code(_ event: &Event) -> Int {
                when &event {
                    .flag(.off), .stop { 0 }
                    .flag(.on(false)) { 1 }
                    .flag(.on(true)) { 2 }
                }
            }
            """
        #expect(errors(source) == [])
    }

    @Test func `enum cases share payload space after the tag`() {
        let source = """
            enum State { case idle, chase(Int), hit(amount: Int, critical: Bool) }
            struct Player(let state: State)
            """
        // Check an enum, and a struct that holds it.
        let input = ParsedModule([parseSource(source).file])
        let checked = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host)
        #expect(checked.diagnostics.isEmpty)
        guard case .structure(let player)? = checked.module.types.declared.last, let state = player.fields.first else {
            Issue.record("expected the player to store a state")
            return
        }

        // The payloads start 8 bytes in, and the larger one takes 16.
        let layout = checked.module.types.layout(of: state.type)
        #expect(layout.size == 24)
        #expect(layout.alignment == 8)
    }
}
