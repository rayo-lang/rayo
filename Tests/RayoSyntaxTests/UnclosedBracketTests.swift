import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

private func errors(_ source: String) -> [ErrorCode] {
    parseSource(source).diagnostics.map(\.code)
}

struct `A newline` {
    @Test(arguments: [
        ("f(a\nb", ["f", "(", "a", "⏎", "b"]),
        ("[a\nb", ["[", "a", "⏎", "b"]),
        ("{ f(a\nb }\nc", ["{", "f", "(", "a", "⏎", "b", "}", "⏎", "c"]),
        ("f((a)\nb", ["f", "(", "(", "a", ")", "⏎", "b"]),
        ("f({ a )\nb }\nc", ["f", "(", "{", "a", ")", "⏎", "b", "}", "⏎", "c"]),
        ("f(a }\nb)\nc", ["f", "(", "a", "}", "⏎", "b", ")", "⏎", "c"]),
    ])
    func `after a bracket that is never closed ends a statement as it does outside it`(
        source: String,
        expected: [String],
    ) {
        #expect(tokens(source) == expected)
    }

    @Test(arguments: [
        ("f(a]\n    b)\nc", ["f", "(", "a", "]", "b", ")", "⏎", "c"]),
        ("[a)\n    b]\nc", ["[", "a", ")", "b", "]", "⏎", "c"]),
        ("f([a\n    b)\nc", ["f", "(", "[", "a", "b", ")", "⏎", "c"]),
        ("[(a\n    b]\nc", ["[", "(", "a", "b", "]", "⏎", "c"]),
    ])
    func `inside a bracket is whitespace up to the bracket that closes it, of its own kind`(
        source: String,
        expected: [String],
    ) {
        #expect(tokens(source) == expected)
    }

    @Test(arguments: ["func", "struct", "enum", "deinit"])
    func `before a declaration ends the one above, though a stray ')' comes after it`(keyword: String) {
        #expect(tokens("f(a\n\(keyword) b)") == ["f", "(", "a", "⏎", keyword, "b", ")"])
        #expect(tokens("f(\n    \(keyword): 1,\n    \(keyword): 2\n)") == [
            "f", "(", keyword, ":", "1", ",", keyword, ":", "2", ")",
        ])
    }
}

struct `A bracket that is never closed` {
    @Test(arguments: [
        ("extern(c) func f(_ s: *Int -> Int32", ErrorCode.unclosedParameters(found: .token("->"))),
        ("struct f(var a: Int", .unclosedFields(found: .newline)),
        ("func f(_ a: Int { copy a }", .unclosedParameters(found: .token("{"))),
        ("func f(_ a: [2 of Int) {}", .unclosedArrayType(found: .token(")"))),
        ("struct f(var a: Int = (1 + 2) {}", .unclosedFields(found: .token("{"))),
        ("enum f { case a(Int }", .unclosedPayload(found: .token("}"))),
        // A list over several lines goes on after each `,`, whatever its next item starts with.
        ("struct f(\n    var a: Int,\n    let b: Int,\n    var c: Int", .unclosedFields(found: .newline)),
        ("struct f(\n    var a: Int,\n    let b: Int\n{\n    func m() {}\n}", .unclosedFields(found: .token("{"))),
        ("struct f(\n    var a: Int = when e { .a { 1 } },\n    let b: Int", .unclosedFields(found: .newline)),
        ("struct f(\n    var a: Int,", .missingFieldKind(found: .newline)),
        ("func f(\n    a: Int,\n    in b: Int\n{\n    g()\n}", .unclosedParameters(found: .token("{"))),
    ])
    func `in a declaration's header is one error, and the declarations after it are read`(
        declaration: String,
        expected: ErrorCode,
    ) {
        // The stray `)` closes nothing that the declarations before it opened.
        let after = "func g() { copy }\nstruct S(var a: Int)\nfunc h(x: Int)) {}"
        let (file, diagnostics) = parseSource("\(declaration)\n\(after)")
        #expect(diagnostics.map(\.code) == [
            expected, .missingCopiedName(found: .token("}")), .missingBlock(found: .token(")")),
        ])
        #expect(file.declarations.map(\.name) == ["f", "g", "S", "h"])
    }

    @Test(arguments: [
        ("print((1 + 2)", ErrorCode.unclosedArguments(found: .newline)),
        ("let a = [1, 2", .unclosedArrayLiteral(found: .newline)),
        ("let a = b[1", .unclosedIndex(found: .newline)),
        ("print([1, 2)", .unclosedArrayLiteral(found: .token(")"))),
        // A `,` at the end of a line takes the label after it, and no statement.
        ("g(1,\n      in: 2,\n      if: 3", .unclosedArguments(found: .newline)),
        ("g(1,", .missingExpression(found: .newline)),
    ])
    func `in a statement is one error, and the statements after it are read`(statement: String, expected: ErrorCode) {
        #expect(errors("func f() {\n    \(statement)\n    let x = 1\n    copy\n}") == [
            expected, .missingCopiedName(found: .newline),
        ])
    }

    @Test func `in an arm inside an array literal is one error, and the literal ends at its own bracket`() {
        #expect(errors("func f() {\n    let a = [when e { .a( { 1 } .b { 2 } }, 3]\n    copy\n}") == [
            .missingExpression(found: .token("{")), .missingCopiedName(found: .newline),
        ])
    }

    // The `func` ends the functions left open before it, but closes none of their brackets, so the `}` before it closes
    // the first `{` by one count and the last by the other.
    @Test(arguments: ["when e { deinit { deinit } func", "when e { deinit { deinit } func } } }"])
    func `and holds a declaration in an arm ends the parse with the file`(value: String) {
        #expect(errors("struct S(var a: Int = \(value)").first == .missingExpression(found: .token("deinit")))
    }
}

struct `A declaration's keyword` {
    @Test(arguments: ["public", "private", "task", "alloc", "unsafe", "hidden"])
    func `begins a declaration after a word that is no modifier, where a name follows it`(word: String) {
        for declaration in ["struct S(\n    var a: Int,\n    var b: Int", "func f(\n    a: Int,\n    in b: Int"] {
            #expect(errors("\(word) \(declaration)\nfunc h() { copy }") == [
                .missingDeclaration(keywords: .inFile, found: .token(word)), .missingCopiedName(found: .token("}")),
            ], "\(declaration)")
        }
    }

    @Test func `begins a declaration in the line after a '[', where a name follows it`() {
        #expect(errors("func f(_ a: [\nfunc h() { copy }") == [
            .missingArrayCount(found: .token("func")), .missingCopiedName(found: .token("}")),
        ])
    }

    @Test(arguments: ["func", "struct", "enum", "deinit"])
    func `misused as a name is one error in a list over several lines, which ends at its own bracket`(word: String) {
        let found = FoundToken.token(word)
        for (declaration, expected) in [
            ("struct f(\n    var \(word): Int,\n    let b: Int,\n)", ErrorCode.missingFieldName(found: found)),
            ("func f(\n    _ \(word): Int,\n    b: Int\n) {}", .missingParameterType(found: found)),
            ("func f(\n    a: \(word),\n    b: Int\n) {}", .missingType(found: found)),
            ("func f(\n    a: \(word) Hit,\n    b: Int\n) {}", .missingType(found: found)),
            ("enum f {\n    case a(\n        x: \(word),\n        y: Int\n    )\n}", .missingType(found: found)),
            ("func f() {\n    let a = [\n        1,\n        2 \(word),\n        3\n    ]\n}",
             .unclosedArrayLiteral(found: found)),
            ("func f() {\n    g(\n        a.\(word) b,\n        3\n    )\n}",
             .unclosedArguments(found: .token("b"))),
            ("func f() {\n    g(\n        1 + \(word) Hit(1),\n        3\n    )\n}", .missingExpression(found: found)),
            ("func f() {\n    let a = [\n        \(word),\n        3\n    ]\n}", .missingExpression(found: found)),
        ] {
            #expect(errors("\(declaration)\nfunc h() { copy }") == [
                expected, .missingCopiedName(found: .token("}")),
            ], "\(declaration)")
        }
    }

    @Test(arguments: [
        ("func", ErrorCode.missingExpression(found: .token("func"))),
        ("func n() {}", .missingExpression(found: .token("func"))),
        ("1; func n() {}", .missingExpression(found: .token("func"))),
        ("static func n() {}", .missingStaticIf(found: .token("func"))),
        ("extern(c) func n()", .missingExpression(found: .token("extern"))),
    ])
    func `in an arm is one error, and the list around the 'when' ends at its own bracket`(
        statement: String,
        expected: ErrorCode,
    ) {
        let source = """
            func f() {
                g(
                    when e {
                        .a {
                            \(statement)
                        }
                        .b { 2 }
                    },
                    3
                )
                copy
            }
            """
        #expect(errors(source) == [expected, .missingCopiedName(found: .newline)])
    }
}
