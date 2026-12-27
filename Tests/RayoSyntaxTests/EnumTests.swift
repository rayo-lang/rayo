import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct EnumTests {
    @Test(arguments: [".idle()", ".some(.idle())", "(.idle())", ".some((.idle()))"])
    func `a case pattern cannot have empty parentheses`(pattern: consuming String) {
        let (_, diagnostics) = parseSource("func f() { when &s { \(pattern) {} } }")
        #expect(diagnostics.map(\.code) == [.emptyCasePattern])
    }

    @Test(arguments: [
        ("case 1", ErrorCode.missingCaseName(found: .token("1"))),
        ("case bad()", .missingType(found: .token(")"))),
        ("case bad(value: )", .missingType(found: .token(")"))),
    ])
    func `a malformed case leaves the next case and function intact`(
        line: consuming String, expected: consuming ErrorCode,
    ) {
        let (file, diagnostics) = parseSource("""
            enum Mode {
                \(line)
                case ready
            }
            func next() {}
            """)
        let codes = [consume expected]
        #expect(diagnostics.map(\.code) == codes)
        #expect(file.declarations.map(\.name) == ["Mode", "next"])
        guard case .enumeration(let mode)? = file.declarations.first?.kind else {
            Issue.record("expected the recovered enum")
            return
        }
        #expect(mode.cases.map(\.name) == ["ready"])
    }

    @Test(arguments: [
        ("case a, b(x: ), c", ["a", "c"], ["b"]),
        ("case a(Int, b: [2 of ]), c", ["c"], ["a"]),
        ("case a, 1, c", ["a", "c"], [nil]),
        ("case a, b(Int, d; case c", ["a", "c"], ["b"]),
        ("case b(x: ), d(y: )", [], ["b", "d"]),
        ("case a,\n    b(x: ),\n    c", ["a", "c"], ["b"]),
        ("case a,", ["a"], [nil]),
        ("case a,\n    case b", ["a", "b"], [nil]),
    ] as [(String, [String], [String?])])
    func `a case that fails to parse is kept by its name, beside the other cases of its line`(
        line: String,
        cases: [String],
        failed: [String?],
    ) {
        let (file, diagnostics) = parseSource("enum E { \(line)\n}")
        guard case .enumeration(let type)? = file.declarations.first?.kind else {
            Issue.record("expected an enum, found \(file.declarations)")
            return
        }
        #expect(type.cases.map(\.name) == cases)
        #expect(type.failedCases.map { $0?.text } == failed)
        #expect(diagnostics.count == failed.count)
    }

    @Test(arguments: [
        ("case a = 0, b = 1, c", 2), ("case a b, c", 1), ("case a(x: Int)), c", 1), ("case a(x: Int) -> Int, c", 1),
    ])
    func `text after a case is reported once, and the cases after it are read`(line: String, errorCount: Int) {
        let (file, diagnostics) = parseSource("enum E { \(line)\n}")
        guard case .enumeration(let type)? = file.declarations.first?.kind else {
            Issue.record("expected an enum, found \(file.declarations)")
            return
        }
        #expect(type.cases.first?.name == "a")
        #expect(type.cases.last?.name == "c")
        #expect(type.failedCases.isEmpty)
        #expect(diagnostics.count == errorCount)
    }

    @Test func `a member of an enum that fails to parse stays in the tree with its name`() {
        let (file, _) = parseSource("enum E {\n    func go(a: ) {}\n    case a\n}")
        guard case .enumeration(let type)? = file.declarations.first?.kind,
              case .failed(let member)? = type.members.first?.kind else {
            Issue.record("expected an enum with a failed member, found \(file.declarations)")
            return
        }
        #expect(member.name == "go")
        #expect(type.cases.map(\.name) == ["a"])
    }

    @Test func `a trailing comma belongs to the payload before the next grouped case`() {
        let (file, diagnostics) = parseSource("enum E { case data(Int, ok: Bool,), empty }")
        #expect(diagnostics.isEmpty)
        guard case .enumeration(let type)? = file.declarations.first?.kind else {
            Issue.record("expected an enum")
            return
        }
        #expect(type.cases.map(\.name) == ["data", "empty"])
        #expect(type.cases.map { $0.payload.count } == [2, 0])
        #expect(type.cases.first?.payload.map(\.label?.text) == [nil, "ok"])
    }

    @Test(arguments: [
        ("when &s {}", ErrorCode.missingExpression(found: .token("}"))),
        ("when &s { .a where {} }", .missingExpression(found: .token("{"))),
        ("when &s { .a }", .missingBlock(found: .token("}"))),
        ("when &s { else {} .a {} }", .unclosedBlock(found: .token("."))),
    ])
    func `malformed arms identify the unexpected token`(body: consuming String, expected: consuming ErrorCode) {
        let (_, diagnostics) = parseSource("func f() { \(body) }")
        let code = consume expected
        #expect(diagnostics.first?.code == code)
    }

    @Test(arguments: [
        // The rest of the arm is skipped, up to the end of its body.
        (".a = { 1 }\n.b { = }", [ErrorCode.missingBlock(found: .token("=")), .missingExpression(found: .token("="))]),
        (".a = { 1 }; .b { = }", [.missingBlock(found: .token("=")), .missingExpression(found: .token("="))]),
        ("else = { 1 }", [.missingBlock(found: .token("="))]),
        // A payload that is never closed ends with the arm's body, and one that is closed is skipped whole.
        (".a(x { 1 }\n.b { = }", [
            .unclosedArguments(found: .token("{")), .missingExpression(found: .token("=")),
        ]),
        (".a(x { 1 }, .c(2)) { 1 }\n.b { = }", [
            .unclosedArguments(found: .token("{")), .missingExpression(found: .token("=")),
        ]),
        (".a(.p(x { 1 }) { 2 }\n.b { = }", [
            .unclosedArguments(found: .token("{")), .missingExpression(found: .token("=")),
        ]),
        // A bracket that is never closed ends with the arms.
        (".b -> g(1", [.missingBlock(found: .token("->"))]),
        (".b = { g(1 }", [.missingBlock(found: .token("="))]),
        (".b = [1 { 1 }", [.missingBlock(found: .token("="))]),
        ("else (= { 1 }", [.missingBlock(found: .token("("))]),
        // An arm without a body ends with its line, or with the arms.
        (".a 1\nM.b { = }", [.missingBlock(found: .token("1")), .missingExpression(found: .token("="))]),
        (".a", [.missingBlock(found: .newline)]),
        ("", [.missingExpression(found: .token("}"))]),
        // No arm follows an `else`, so whatever does is reported once and skipped.
        ("else { 1 }\n.a { = }\n.b { = }", [.unclosedBlock(found: .token("."))]),
        ("else { 1 } )", [.unclosedBlock(found: .token(")"))]),
        ("else { 1 } 5", [.unclosedBlock(found: .token("5"))]),
        ("else { 1 }\nlet x = 1", [.unclosedBlock(found: .token("let"))]),
    ])
    func `the parser goes on after an arm that fails, and after its 'when'`(arms: String, expected: [ErrorCode]) {
        // An error past the `when` shows that its braces were matched.
        let (file, diagnostics) = parseSource("func f() {\n    when m {\n\(arms)\n}\n    copy\n}\nfunc g() {}")
        #expect(diagnostics.map(\.code) == expected + [.missingCopiedName(found: .newline)])
        #expect(file.declarations.count == 2)
    }

    @Test(arguments: [
        // The bracket left open takes the arm's brace, and the arm's body takes that of the `when`.
        (".a { 1 ( }", [ErrorCode.unendedStatement(found: .token("(")), .missingExpression(found: .token("let"))]),
        (".a { let x 5 + g(1 }", [.unendedStatement(found: .token("5")), .missingExpression(found: .token("let"))]),
        ("else { 1 ( }", [.unendedStatement(found: .token("(")), .unclosedBlock(found: .token("let"))]),
    ])
    func `an arm whose body runs past its 'when' ends the 'when' at the next statement`(
        arm: String,
        expected: [ErrorCode],
    ) {
        let source = "func f() {\n    when m {\n        \(arm)\n    }\n    let y = 1\n}\nfunc g() {\n    copy\n}"
        #expect(parseSource(source).diagnostics.map(\.code) == expected + [.missingCopiedName(found: .newline)])
    }

    @Test func `a declaration's keyword used as a label ends no function`() {
        let source = """
            func f() {
                when m {
                    .a = {}
                    .b { = }
                }
                g(func: 1, enum: 2)
            }
            """
        #expect(parseSource(source).diagnostics.map(\.code) == [
            .missingBlock(found: .token("=")), .missingExpression(found: .token("=")),
        ])
    }

    @Test(arguments: [".a {", ".a {}", "else {", "else {}"])
    func `a 'when' cut off by the end of the file is reported once beside its function`(arm: String) {
        #expect(parseSource("func f() {\n    when m {\n\(arm)").diagnostics.map(\.code) == [
            .unclosedBlock(found: .endOfFile), .unclosedBlock(found: .endOfFile),
        ])
    }

    @Test(arguments: [
        // A statement after the arms shows that their closing brace is missing.
        (".a {}\nlet x = 1", ErrorCode.missingExpression(found: .token("let"))),
        (".a {}\nprint(1)", .missingBlock(found: .newline)),
        ("else {}\nlet x = 1", .unclosedBlock(found: .token("let"))),
        ("else {}\nprint(1)", .unclosedBlock(found: .token("print"))),
    ])
    func `the declarations after a 'when' that is never closed are still read`(arms: String, expected: ErrorCode) {
        // The function's own closing brace is taken for the one that is missing, wherever the function stands.
        let places = [
            ("", ""),
            ("struct S(var a: Int) {", "}"),
            ("extern(c) func h()\nstatic if true {", "}"),
        ]
        for (before, after) in places {
            for statement in ["when m {\n\(arms)", "if c {\nwhen m {\n\(arms)\n}"] {
                let source = """
                    \(before)
                    func f() {
                    \(statement)
                    }
                    \(after)
                    func g() {
                        copy
                    }
                    """
                #expect(parseSource(source).diagnostics.map(\.code) == [
                    expected, .missingCopiedName(found: .newline),
                ])
            }
        }
    }

    @Test(arguments: ["Self.a,\nSelf.b {}", "M.a,\nM.b {}", ".a,\n.b {}", "true,\nfalse {}"])
    func `an arm's patterns may span lines, whatever each starts with`(arm: String) {
        #expect(parseSource("func f() { when m {\n\(arm)\n.c {} } }").diagnostics.isEmpty)
    }

    @Test func `when accepts grouped patterns, nested cases, guards and a fallback`() {
        let (file, diagnostics) = parseSource("""
            func speed(_ s: &State) -> Int {
                when &s {
                    .idle, .stunned { 0 }
                    .chase(.target(t), _) where t > 5 { 10 }
                    else { 4 }
                }
            }
            """)
        #expect(diagnostics.isEmpty)
        guard let expression = file.firstFunctionBody?.singleExpression, case .when(let match) = expression.kind,
              case .reference(let subject) = match.subject.kind, subject.unqualifiedName?.text == "s" else {
            Issue.record("expected a match on &s")
            return
        }
        #expect(match.arms.map { $0.patterns.count } == [2, 1, 0])
        #expect(match.arms.map { $0.condition != nil } == [false, true, false])
        #expect(expression.children.count == 8)
        guard case .call(let callee, let parts)? = match.arms.dropFirst().first?.patterns.first?.kind,
              case .name(.implicit, let outerCase) = callee.kind,
              case .call(let nested, let bindings)? = parts.first?.value.kind,
              case .name(.implicit, let innerCase) = nested.kind else {
            Issue.record("expected .chase(.target(t), _)")
            return
        }
        #expect(outerCase.text == "chase")
        #expect(innerCase.text == "target")
        #expect(bindings.first?.value.unqualifiedName?.text == "t")
        #expect(parts.last?.value.unqualifiedName?.text == "_")
    }

    @Test func `an enum can interleave grouped cases, payloads and methods`() {
        let (file, diagnostics) = parseSource("""
            enum State {
                case idle, stunned
                func speed() -> Int { 0 }
                case chase(Int, fast: Bool)
            }
            """)
        #expect(diagnostics.isEmpty)
        #expect(file.declarations.map(\.name) == ["State"])
        guard case .enumeration(let type)? = file.declarations.first?.kind else {
            Issue.record("expected an enum declaration")
            return
        }
        #expect(type.cases.map(\.name) == ["idle", "stunned", "chase"])
        #expect(type.cases.last?.payload.map(\.label?.text) == [nil, "fast"])
        #expect(type.cases.last?.payload.map(\.type.spelling) == ["Int", "Bool"])
        #expect(type.members.map(\.name) == ["speed"])
    }
}
