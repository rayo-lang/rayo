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
}
