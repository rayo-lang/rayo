import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

private func errors(_ source: String) -> [ErrorCode] {
    parseSource(source).diagnostics.map(\.code)
}

struct ParserErrorTests {
    @Test(arguments: ["1.", ".5", "1e", "1e+"])
    func `a float literal that leaves out digits is one error`(literal: String) {
        #expect(errors("func f() {\n    let x = \(literal)\n    print(x)\n}").count == 1)
        #expect(errors("func f() {\n    print(\(literal))\n}").count == 1)
    }

    @Test(arguments: [".5", ".0", ".5e3"])
    func `a float literal without a digit before its '.' says to write one`(literal: String) {
        #expect(errors("func f() { print(\(literal)) }") == [.floatWithoutLeadingDigit])
    }

    @Test(arguments: ["0xFF", "1_000", "0b101", "1_0.50e2"])
    func `an unexpected number keeps its original spelling in the diagnostic`(_ literal: String) {
        let diagnostics = errors("func \(literal)() {}")
        #expect(diagnostics == [.missingFunctionName(found: .token(literal))])
    }

    @Test("the parser recovers at the next statement, and reports every error")
    func statementRecovery() {
        #expect(errors("func f() {\n    let = 1\n    let y = 2\n    x = )\n}") == [
            .missingBindingName(found: .token("=")), .missingExpression(found: .token(")")),
        ])
    }

    @Test("a function whose header fails still has its body parsed, and the parser goes on at the next declaration")
    func declarationRecovery() {
        #expect(errors("func f(x) {\n    copy\n}\nfunc g() { copy }") == [
            .missingParameterType(found: .token(")")), .missingCopiedName(found: .newline),
            .missingCopiedName(found: .token("}")),
        ])
    }

    @Test(arguments: [
        ("func f(x, y: Int = ) {}", [
            ErrorCode.missingParameterType(found: .token(",")), .missingExpression(found: .token(")")),
        ]),
        ("struct S(a: Int, var 1: Bool)", [
            .missingFieldKind(found: .token("a")), .missingFieldName(found: .token("1")),
        ]),
        ("func (x: Int) {\n    copy\n}", [
            .missingFunctionName(found: .token("(")), .missingCopiedName(found: .newline),
        ]),
        ("func f(x {\n    copy\n}", [
            .missingParameterType(found: .token("{")), .missingCopiedName(found: .newline),
        ]),
        ("struct 1 {\n    func f() { copy }\n}", [
            .missingStructName(found: .token("1")), .missingCopiedName(found: .token("}")),
        ]),
        ("func f(x: Int = (1 +), y) {\n    copy\n}", [
            .missingExpression(found: .token(")")), .missingParameterType(found: .token(")")),
            .missingCopiedName(found: .newline),
        ]),
        ("struct S(var a: Int = (1 +), var b: Int) {\n    func f() { copy }\n}", [
            .missingExpression(found: .token(")")), .missingCopiedName(found: .token("}")),
        ]),
        ("func f(x: Int = if true { 1) } else 2, y: Int) {\n    copy\n}", [
            .unendedStatement(found: .token(")")), .missingBlock(found: .token("2")),
            .missingCopiedName(found: .newline),
        ]),
        ("func f(x: = if true { 1 } else { 2 }, y) {\n    copy\n}", [
            .missingType(found: .token("=")), .missingParameterType(found: .token(")")),
            .missingCopiedName(found: .newline),
        ]),
        ("func f(1, x: Int = if true { ( } else { 2 }, y {}, z) {\n    copy\n}", [
            .missingParameterName(found: .token("1")), .missingExpression(found: .token("}")),
            .missingParameterType(found: .token("{")), .missingParameterType(found: .token(")")),
            .missingCopiedName(found: .newline),
        ]),
        ("func f(x: Int = ((1 +)) {\n    copy\n}", [
            .missingExpression(found: .token(")")), .missingCopiedName(found: .newline),
        ]),
        ("enum E {\n    case a([2 of [Int]), c\n}\nfunc f() { copy }", [
            .missingArrayCount(found: .token("Int")), .missingCopiedName(found: .token("}")),
        ]),
        ("func f(x: Int y: Int = if true { 1 } else { 2 }) {\n    copy\n}", [
            .unclosedParameters(found: .token("y")), .missingCopiedName(found: .newline),
        ]),
        ("struct S(var a: Int b: Int = if true { 1 } else { 2 }) {\n    func f() { copy }\n}", [
            .unclosedFields(found: .token("b")), .missingCopiedName(found: .token("}")),
        ]),
    ])
    func `an error in a declaration's header leaves the parser reporting the errors after it`(
        source: String, expected: [ErrorCode],
    ) {
        #expect(errors(source) == expected)
    }

    @Test("declarations are separated by newlines or ';'")
    func separated() {
        #expect(errors("func a() {}\n\nfunc b() -> Int { 1 }; func c() {}") == [])
        #expect(errors("func a() {} func b() {}") == [.unendedDeclaration(found: .token("func"))])
    }

    @Test("the lexer's and the parser's errors come in source order")
    func sourceOrder() {
        #expect(errors("func f() {\n    let = 1\n    let s = 0x\n}") == [
            .missingBindingName(found: .token("=")), .missingDigits(prefix: "0x"),
        ])
    }

    @Test("a statement that holds unexpected characters is reported once, at the first")
    func unexpectedOncePerStatement() {
        #expect(errors("func f() {\n    print(\"it's a.b\")\n    x$0 = 2\n}") == [
            .unexpectedCharacter(character: "\""), .unexpectedCharacter(character: "$"),
        ])
        #expect(errors("func f() {\n    print(\"}\")\n    print(1)\n}") == [.unexpectedCharacter(character: "\"")])
    }

    @Test(arguments: [
        ("$", "'$'"), ("é", "'é'"), ("\"", "'\"'"),
        // A no-break space, a NUL and a byte order mark can't be seen, so each is named by its code point.
        ("\u{A0}", "U+00A0"), ("\0", "U+0000"), ("\u{FEFF}", "U+FEFF"),
    ])
    func `an unexpected character is shown where it can be seen, and named by its code point elsewhere`(
        character: String,
        name: String,
    ) {
        #expect(errors("func f() {\n    x \(character)\n}").map(\.message) == ["unexpected character \(name)"])
    }

    @Test(arguments: [
        "self", "mutable", "mutating", "ref", "for", "in",
        // Words that later versions give a meaning.
        "const", "task", "protocol", "extension", "typealias", "import", "public", "private", "init", "guard",
        "repeat", "throw", "try", "catch", "do", "defer", "borrow", "any", "some", "with", "await", "unchecked",
        "alloc", "as", "is", "nil", "associatedtype", "subscript",
    ])
    func `a reserved word names nothing`(word: String) {
        let found = FoundToken.token(word)
        #expect(errors("func f() { let \(word) = 1 }") == [.missingBindingName(found: found)])
        #expect(errors("func f() { var \(word) = 1 }") == [.missingBindingName(found: found)])
        #expect(errors("func f(\(word): Int) {}") == [.missingParameterName(found: found)])
        #expect(errors("func \(word)() {}") == [.missingFunctionName(found: found)])
        #expect(errors("struct \(word) {}") == [.missingStructName(found: found)])
        #expect(errors("enum \(word) {}") == [.missingEnumName(found: found)])
        #expect(errors("enum E { case \(word) }") == [.missingCaseName(found: found)])
        #expect(errors("struct S(let \(word): Int)") == [.missingFieldName(found: found)])
        #expect(errors("func f(x: Int) -> \(word) { x }") == [.missingType(found: found)])

        // A list over several lines goes on after the word.
        #expect(errors("struct S(\n    var \(word): Int,\n    var b: Int,\n)") == [.missingFieldName(found: found)])
        #expect(errors("func f(\n    _ \(word): Int,\n    b: Int\n) {}") == [.missingParameterType(found: found)])
        #expect(errors("enum E {\n    case a(\n        \(word): Int,\n        b: Int\n    )\n}") == [
            .missingFieldName(found: found),
        ])
    }

    @Test(arguments: ["mutate", "get", "set", "move", "of", "error", "prefix", "union", "borrows", "outlives"])
    func `a word that is a keyword only in some places names anything elsewhere`(word: String) {
        let source = """
            struct \(word)(let \(word): Int)
            enum E { case \(word) }
            func \(word)(\(word): Int) -> \(word) {
                let \(word) = \(word)
                return \(word)(\(word): \(word).\(word))
            }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f(x: &) {}", ErrorCode.missingType(found: .token(")"))),
        ("func f(x: mutable &) {}", .missingType(found: .token(")"))),
        ("func f(x: mutable Int) {}", .missingType(found: .token("mutable"))),
        ("func f(x: owned Int) {}", .unclosedParameters(found: .token("Int"))),
    ])
    func `a reference parameter's '&' needs a type after it, and 'mutable' needs a '&'`(
        source: String, expected: ErrorCode,
    ) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { g(&e) }", "func f() { g(&e.stats.hp, by: &a[i].n) }", "func f() {\n    g(&e\n        .hp)\n}",
        "func f() { g(mutable e) }", "func f() { ref let x = mutable e.stats[i] }", "func f() { g(&make()) }",
        "func f() { ref let x = &make(1).stats[0].hp }", "func f() { g(mutable make()) }",
        "func f() { ref var x = mutable make(1).stats[0].hp }", "func f() { g(mutable &e) }",
    ])
    func `'&' and 'mutable' take a name, and the calls, members and elements after it`(source: String) {
        #expect(errors(source) == [])
    }

    // Checking says which of these is a place that can change.
    @Test(arguments: [
        "func f() { g(mutable 1) }", "func f() { g(mutable -1) }", "func f() { g(mutable [1, 2][0]) }",
        "func f() { g(mutable (e).hp) }", "func f() { g(mutable !c) }", "func f() { g(mutable copy e.hp) }",
    ])
    func `'mutable' takes any unary expression`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { g(&) }", ErrorCode.missingLentName(found: .token(")"))),
        ("func f() { g(&(e).hp) }", .missingLentName(found: .token("("))),
        ("func f() { g(&1) }", .missingLentName(found: .token("1"))),
        ("func f() { g(mutable &1) }", .missingLentName(found: .token("1"))),
        ("func f() { g(mutable) }", .missingExpression(found: .token(")"))),
        ("func f() {\n    a & b\n}", .unendedStatement(found: .token("&"))),
    ])
    func `'&' needs a name first, 'mutable' an expression, and '&' stands only before a place`(
        source: String, expected: ErrorCode,
    ) {
        #expect(errors(source) == [expected])
    }

    @Test("an unclosed block is reported at the end of the file")
    func unclosed() {
        #expect(errors("func f() {\n    x = 1\n") == [.unclosedBlock(found: .endOfFile)])
    }

    @Test("a stray '}' is reported and skipped")
    func strayBrace() {
        #expect(errors("}\nfunc f() {}") == [.unmatchedBrace])
    }

    @Test(arguments: [
        ("}\nfunc f() {}", "the '}' has no matching '{'"),
        ("func f() { let = 1 }", "expected the local's name, found '='"),
        ("func f() { var x = 1, = 2 }", "expected the local's name, found '='"),
    ])
    func `a parsing error's message says what is wrong in the terms the source uses`(
        source: String, message: String,
    ) {
        #expect(errors(source).map(\.message) == [message])
    }

    @Test func `'return' takes a value on its own line, and a 'return' that ends its line takes none`() {
        // A `return` with its value on its line, one that ends its line before a value, and one in an `if` parse.
        let source = """
            func f() -> Int { return 1 }
            func g() {
                return
                1
            }
            func h() { if true { return } }
            """
        #expect(errors(source) == [])

        // A value that doesn't end the statement, a missing value, and `return` as a name are each an error.
        #expect(errors("func f() { return 1 2 }") == [.unendedStatement(found: .token("2"))])
        #expect(errors("func f() { return ) }") == [.missingExpression(found: .token(")"))])
        #expect(errors("func f() { let return = 1 }") == [.missingBindingName(found: .token("return"))])
    }

    @Test("parameters and arguments are separated by commas, may end in one, and may carry keyword labels")
    func parameters() {
        #expect(errors("func f(_ a: Int, in b: Bool, c: Int,) { f(1, in: true, c: 2,) }") == [])
        #expect(errors("func f(if x: Int) { f(if: 1) }") == [])
        #expect(errors("func f(if x: Int, else y: Int) { f(if: 1, else: 2) }") == [])
        #expect(errors("func f(a: Int,, b: Int) {}") == [.missingParameterName(found: .token(","))])
        #expect(errors("func f(a b c: Int) {}") == [.missingParameterType(found: .token("c"))])
    }

    @Test(arguments: Keyword.allCases)
    func `any keyword labels a parameter`(_ keyword: Keyword) {
        #expect(errors("func f(\(keyword.rawValue) x: Int) { f(\(keyword.rawValue): x) }") == [])
    }

    @Test(arguments: Keyword.allCases)
    func `any keyword names an implicit member after a '.'`(_ keyword: Keyword) {
        #expect(errors("func f() { g(.\(keyword.rawValue), .\(keyword.rawValue)(x)) }") == [])
    }

    // `alloc` is left out: after a value, `.alloc` begins an allocation from the allocator before the `.`, and names no
    // member.
    @Test(arguments: Keyword.allCases.filter { $0 != .alloc })
    func `any keyword names a value's member after a '.'`(_ keyword: Keyword) {
        #expect(errors("func f() { g(x.\(keyword.rawValue), x.\(keyword.rawValue)(1)) }") == [])
    }

    @Test(arguments: Keyword.allCases)
    func `a keyword before a colon labels the argument`(_ keyword: Keyword) throws {
        let (file, diagnostics) = parseSource("func main() { f(\(keyword.rawValue): 1) }")
        #expect(diagnostics.isEmpty)
        guard case .call(_, let arguments)? = file.firstFunctionBody?.singleExpression?.kind else {
            Issue.record("Expected a call")
            return
        }

        let argument = try #require(arguments.first)
        #expect(argument.label == keyword.rawValue)
    }

    @Test("a declaration binds one name or several, separated by commas, each with or without a type and a value",
          arguments: [
        "let x", "var x: Int", "let x = 1", "let lo: Int, hi: Int", "var a = 1, b: Bool, c: Int = 2, d",
    ])
    func declarations(declaration: String) {
        #expect(errors("func f() {\n    \(declaration)\n    \(declaration); print(1)\n}") == [])
    }

    @Test("a declaration's bindings are each checked for a name", arguments: [
        ("func f() { let x, }", ErrorCode.missingBindingName(found: .token("}"))),
        ("func f() { var x = 1, = 2 }", .missingBindingName(found: .token("="))),
        ("func f() { let x = }", .missingExpression(found: .token("}"))),
        ("func f() { let x = 1,\n}", .missingBindingName(found: .token("}"))),
        ("func f() { let x = 1,\nlet y = 2 }", .missingBindingName(found: .newline)),
        ("func f() { let x = 1,\nprint(x) }", .unendedStatement(found: .token("("))),
    ])
    func malformedBindings(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test("malformed declarations and statements", arguments: [
        ("let x = 1", ErrorCode.missingDeclaration(keywords: .inFile, found: .token("let"))),
        ("func f() -> Int", .missingBlock(found: .endOfFile)),
        ("func f() { copy }", .missingCopiedName(found: .token("}"))),
        ("func f() { _ = = 1 }", .missingExpression(found: .token("="))),
    ])
    func malformed(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "struct S", "struct S()", "struct S {}", "struct S(var a: Int, let b: Bool,)", "struct S(var a)",
        "struct S(\n    var a: Int,\n    let b: Bool\n) {\n}", "func f() {}\nstruct S(let a: S)\nfunc g() {}",
    ])
    func `a struct is a name, an optional header of fields with optional types, and an optional empty body`(
        source: String,
    ) {
        #expect(errors(source) == [])
    }

    @Test(arguments: ["struct S(var a: Int = 1)", "struct S(var a = 1 + 2, let b: Bool)"])
    func `a field may have a default value, with or without a type`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("struct 1", ErrorCode.missingStructName(found: .token("1"))),
        ("struct S(a: Int)", .missingFieldKind(found: .token("a"))),
        ("struct S(var 1: Int)", .missingFieldName(found: .token("1"))),
        ("struct S(var a: Int b: Int)", .unclosedFields(found: .token("b"))),
        ("struct S(var a: Int,, var b: Int)", .missingFieldKind(found: .token(","))),
        ("struct S(var a:)", .missingType(found: .token(")"))),
        ("struct S { let x = 1 }", .missingDeclaration(keywords: .inType, found: .token("let"))),
        ("struct S { func f() {}", .unclosedStructBody(found: .endOfFile)),
        ("struct S {}\nlet x = 1", .missingDeclaration(keywords: .inFile, found: .token("let"))),
    ])
    func `malformed struct declarations`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "extern(c) func abs(_ x: CInt) -> CInt", "extern(c) func exit(_ status: CInt)", "extern(c) func f()",
        "extern(d) func f()", "extern(c) func f(count n: UInt,) -> *UInt8\nfunc main() {}",
    ])
    func `an 'extern' function is a language in parentheses, then a function's header`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("extern func f()", ErrorCode.missingExternLanguage(found: .token("func"))),
        ("extern() func f()", .missingExternLanguage(found: .token(")"))),
        ("extern(c func f()", .missingExternLanguage(found: .token("func"))),
        ("extern(c) f()", .missingExternFunc(found: .token("f"))),
        ("extern(c) func f(x)", .missingParameterType(found: .token(")"))),
        ("extern(c) func f() -> Int g()", .unendedDeclaration(found: .token("g"))),
    ])
    func `malformed 'extern' functions`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test func `a body on an 'extern' function is reported, and the parser goes on after it`() {
        #expect(errors("extern(c) func abs(_ x: CInt) -> CInt {\n    copy\n}\nfunc g() { copy }") == [
            .externFunctionBody, .missingCopiedName(found: .newline), .missingCopiedName(found: .token("}")),
        ])
    }

    @Test func `each item in a struct's body that begins no declaration is reported, and the parser goes on`() {
        #expect(errors("struct S {\n    func f() {}\n    let x = 1\n    var y\n}\nfunc g() { copy }") == [
            .missingDeclaration(keywords: .inType, found: .token("let")),
            .missingDeclaration(keywords: .inType, found: .token("var")),
            .missingCopiedName(found: .token("}")),
        ])
    }

    @Test(arguments: [
        "func f() { print(e.hp) }", "func f() { print(-e.hp.max + f().x * (e).y) }", "func f() { print(e.if) }",
        "func f() { print(e.0) }", "func f() {\n    let a = e\n        .hp\n}",
    ])
    func `a member follows a value and a '.', and may be a keyword or an integer`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { print(e.) }", ErrorCode.missingMemberName(found: .token(")"))),
        ("func f() { print(e.(hp)) }", .missingMemberName(found: .token("("))),
        ("func f() { print(.) }", .missingMemberName(found: .token(")"))),
    ])
    func `a '.' needs a value before it and a member's name after it`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { print(.hp) }", "func f() { print(.zero.hp + -.one) }", "func f() { let a: Int = .if }",
    ])
    func `an implicit member is a '.' and a member's name, where an expression may stand`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        "func f() { g(1) }", "func f() { e.hit(by: 2) }", "func f() { .make(1) }", "func f() { e.stats.reset() }",
        "func f() { print(a.b(1).c(2)) }", "func f() { (e).hit(2) }", "func f() {\n    e\n        .hit(by: 2)\n}",
    ])
    func `a call follows a name, a member or an implicit member`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { g(1)(2) }", ErrorCode.unendedStatement(found: .token("("))),
        ("func f() { 1(2) }", .unendedStatement(found: .token("("))),
        ("func f() { (1 + g)(2) }", .unendedStatement(found: .token("("))),
        ("func f() { (g)(2) }", .unendedStatement(found: .token("("))),
        ("func f() { (e.hit)(2) }", .unendedStatement(found: .token("("))),
    ])
    func `a call follows nothing but a name, a member or an implicit member`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { print(copy e.hp) }", "func f() { print(copy e.stats.hp + copy e.0) }",
        "func f() { print(copy e.if) }", "func f() {\n    let a = copy e\n        .hp\n}",
    ])
    func `'copy' takes a name and the members after it`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { print(copy e.) }", ErrorCode.missingMemberName(found: .token(")"))),
        ("func f() { print(copy (e).hp) }", .missingCopiedName(found: .token("("))),
    ])
    func `'copy' needs a name first, and a member's name after each '.'`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { print(consume e) }", "func f() { let s = consume e.stats.hp + consume a[i].n }",
        "func f() {\n    let a = consume e\n        .hp\n}",
    ])
    func `'consume' takes a name and the members and elements after it`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { consume }", ErrorCode.missingConsumedName(found: .token("}"))),
        ("func f() { print(consume (e).hp) }", .missingConsumedName(found: .token("("))),
    ])
    func `'consume' needs a name first`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        ("func f() { ref let a = &e.hp }", LocalBindingKind.refLet),
        ("func f() { ref var a: Int = b, c = d }", .refVar),
        ("func f() { let a = 1 }", .let), ("func f() { var a: Int }", .var),
    ])
    func `a declaration's words say whether its bindings refer to a place, and whether they may change`(
        source: String,
        kind: LocalBindingKind,
    ) {
        let (file, errors) = parseSource(source)
        guard case .declaration(let declared, _)? = file.firstFunctionBody?.statements.first?.kind else {
            Issue.record("expected a function whose body starts with a declaration")
            return
        }
        #expect(errors == [])
        #expect(declared == kind)
    }

    @Test(arguments: [
        ("func f() { ref a = b }", ErrorCode.missingReferenceKind(found: .token("a"))),
        ("func f() { ref let a }", .missingReferencedPlace(found: .token("}"))),
        ("func f() { ref let a: Int }", .missingReferencedPlace(found: .token("}"))),
        ("func f() { ref var a = b, c }", .missingReferencedPlace(found: .token("}"))),
    ])
    func `a 'ref' takes 'let' or 'var', and each of its bindings a place`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test func `a struct's body that the file ends inside is reported at the file's end`() {
        #expect(errors("struct S {") == [.unclosedStructBody(found: .endOfFile)])
    }

    @Test(arguments: [
        "func f(_ a: [2 of Int]) -> [0 of Bool] { g() }", "struct S(var a: [3 of [2 of S]])",
        "func f() { let a: [ 4 of Pair ] = g() }", "func f() { var a: [\n    2 of Int\n] }",
    ])
    func `an array type is '[', a count, 'of', the element's type and ']'`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f(_ a: *) {}", ErrorCode.missingType(found: .token(")"))),
        ("func f(_ a: * ) {}", .missingType(found: .token(")"))),
        ("func f(_ a: *&Int) {}", .missingType(found: .token("&"))),
    ])
    func `a '*' with no type after it is reported at what it found`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        ("func f(_ a: [of Int]) {}", ErrorCode.missingArrayCount(found: .token("of"))),
        ("func f(_ a: [-1 of Int]) {}", .missingArrayCount(found: .token("-"))),
        ("func f(_ a: [18446744073709551616 of Int]) {}", .literalExceeds64Bits),
        ("func f(_ a: [2 Int]) {}", .missingArrayOf(found: .token("Int"))),
        ("func f(_ a: [2 of]) {}", .missingType(found: .token("]"))),
        ("func f(_ a: [2 of Int) {}", .unclosedArrayType(found: .token(")"))),
    ])
    func `a malformed array type is reported at what it found`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { let a = [] }", "func f() { let a = [1, 2, 3,] }", "func f() { g([[1], [x + 1, copy y.z]]) }",
        "func f() {\n    let a = [\n        1,\n        2\n    ]\n    print(1)\n}",
    ])
    func `an array literal is '[', elements separated by commas that may end in one, and ']'`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { let a = [1, 2 }", ErrorCode.unclosedArrayLiteral(found: .token("}"))),
        ("func f() { let a = [1,, 2] }", .missingExpression(found: .token(","))),
    ])
    func `a malformed array literal is reported at what it found`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test(arguments: [
        "func f() { print(a[0]) }", "func f() { print(g()[i + 1][0].hp) }", "func f() { print((a)[0]) }",
        "func f() { print(copy a[i].hp + copy grid[1][2]) }", "func f() {\n    let x = b[\n        0\n    ]\n}",
        "func f() {\n    let x = b\n    [1, 2]\n}",
    ])
    func `an element is '[', an index and ']' after a value, or after the place 'copy' names`(source: String) {
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("func f() { print(a[0) }", ErrorCode.unclosedIndex(found: .token(")"))),
        ("func f() { print(a[]) }", .missingExpression(found: .token("]"))),
        ("func f() { print(copy a[0) }", .unclosedIndex(found: .token(")"))),
    ])
    func `a malformed element is reported at what it found`(source: String, expected: ErrorCode) {
        #expect(errors(source) == [expected])
    }

    @Test func `an array literal that fails is skipped whole, and the parser goes on at the next statement`() {
        // The `[` keeps the newline inside the literal from ending the statement, so the `copy` after it is the next.
        #expect(errors("func f() {\n    let a = [1, ,\n    2]\n    copy\n}") == [
            .missingExpression(found: .token(",")), .missingCopiedName(found: .newline),
        ])
    }
}
