import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

private func errors(_ source: String) -> [ErrorCode] {
    parseSource(source).diagnostics.map(\.code)
}

/// Functions, a struct and an external function, the last of which fails to parse, and that failure.
private let later = "func h() {}\nstruct P(var x: Int)\nextern(c) func puts(_ s: *Int)\nfunc k() { copy }"
private let laterError = ErrorCode.missingCopiedName(found: .token("}"))
private let laterNames = ["h", "P", "puts", "k"]

struct `A '}' that is missing` {
    @Test(arguments: [
        "func g() {\n    if c {\n        print(1)\n}",
        "func g() {\n    print(1)",
        "func g() {\n    while c {\n        for x in xs { print(x)\n    }\n}",
        "func g() {\n    if c {\n        print(1)\n    } else {\n        print(2)\n}",
        "func g() {\n    let x = if c { 1 } else { 2\n}",
    ])
    func `in a function is one error at the declaration after it, and those that follow are read`(function: String) {
        let (file, diagnostics) = parseSource("\(function)\n\(later)")
        #expect(diagnostics.map(\.code) == [.unclosedBlock(found: .token("func")), laterError])
        #expect(file.declarations.map(\.name) == ["g"] + laterNames)
    }

    @Test func `is reported at a 'static if' of declarations, and not at one of statements`() {
        let branches = "static if a && b { extern(c) func e() } else { func e() {} }"
        #expect(errors("func g() {\n    if c {\n}\n\(branches)\n\(later)") == [
            .unclosedBlock(found: .token("static")), laterError,
        ])
        #expect(errors("func g() {\n    if c {\n    static if a { copy }\n}\n\(later)") == [
            .missingCopiedName(found: .token("}")), .unclosedBlock(found: .token("func")), laterError,
        ])
    }

    @Test(arguments: [
        ("func b() {}", "func"),
        ("mutating func b() {}", "mutating"),
        ("static func b() {}", "static"),
        ("extern(c) func b()", "extern"),
        ("struct b(var x: Int)", "struct"),
        ("enum b { case c }", "enum"),
        ("deinit {}", "deinit"),
    ])
    func `is reported at the first word of the declaration, whatever begins it`(next: String, found: String) {
        // The struct's own brace is taken for the one that the method lacks.
        let source = "struct S {\n    func a() {\n        if c {\n    }\n    \(next)\n}\nfunc h() { copy }"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.map(\.code) == [.unclosedBlock(found: .token(found)), laterError])
        #expect(file.declarations.map(\.name) == ["S", "h"])
    }

    @Test func `is one error in each function that lacks one`() {
        let function = "() {\n    if c {\n}\n"
        #expect(errors("func a\(function)func b\(function)func c() {}") == [
            .unclosedBlock(found: .token("func")), .unclosedBlock(found: .token("func")),
        ])
    }

    // Every `{` in the file has a `}` then, so only the indentation shows where the function ends.
    @Test(arguments: [
        ("func g() {\n    if c {\n        print(1)\n}", "g"),
        ("struct S {\n    func a() {\n        if c {\n    }\n    static func b() {}\n}", "S"),
    ], ["func z() {\n    if c { x = 1 } }\n    print(2)\n}", "func z() {}\n}"])
    func `is one error at the next declaration in the function's column, though a later '}' is one too many`(
        unclosed: (declaration: String, name: String),
        extra: String,
    ) {
        let (file, diagnostics) = parseSource("\(unclosed.declaration)\n\(later)\n\(extra)")
        let found = unclosed.name == "S" ? "static" : "func"
        #expect(diagnostics.map(\.code) == [.unclosedBlock(found: .token(found)), laterError, .unmatchedBrace])
        #expect(file.declarations.map(\.name) == [unclosed.name] + laterNames + ["z"])
    }

    // The `}` of the type ends its last method, so the type goes on up to a declaration in its own column.
    @Test(arguments: [
        "static if x {\n    func p() {}\n}\nfunc m() {}\nstatic if y {\n    func q() {}\n}", "func p() {}",
        "extern(c) func p()", "struct T(var x: Int)",
    ])
    func `in a type's last method is one error, at the next declaration in the type's column`(next: String) {
        let found = FoundToken.token(String(next.prefix { $0.isLetter }))
        for (type, expected) in [
            ("struct S {\n    func a() {}", ErrorCode.unclosedStructBody(found: found)),
            ("enum S {\n    case a", .unclosedBlock(found: found)),
        ] {
            let before = "\(type)\n    func b() {\n        if c {\n        }\n}\n"
            let (file, diagnostics) = parseSource("\(before)\(next)\n\(later)")
            #expect(diagnostics.map(\.code) == [expected, laterError])
            #expect(diagnostics.first?.range?.start.line == before.count(where: \.isNewline) + 1)
            #expect(file.items.count == 1 + parseSource("\(next)\n\(later)").file.items.count)
        }
    }

    // Only the struct in both `static if`s is seen to begin outside the function, whose braces all have their pairs.
    @Test func `leaves the declarations after it alone, where a 'static if' in another comes first`() {
        let match = "when e {\n        E.a { when f {\n        if c {\n        }\n    }"
        let function = "func g() {\n    let r = \(match)\n    x = 1\n}"
        let conditional = "static if c {\n    static if d {\n        struct S\n    }\n}"
        let (_, diagnostics) = parseSource("\(function)\n\(conditional)\nfunc z() {}")
        #expect(diagnostics.allSatisfy { $0.range.map { $0.start.line <= 8 } ?? false })
    }

    @Test func `isn't found in a type that is closed around a member in the type's column`() {
        let source = "struct S {\n    func a() {}\nfunc b() {}\n}\nfunc c() {\n    if d {\n}\nfunc e() {}"
        #expect(errors(source) == [.unclosedBlock(found: .token("func"))])
        #expect(memberNames(source) == ["a", "b"])
    }

    @Test func `isn't found where the function's own statements aren't indented`() {
        #expect(errors("func a() {\nfunc b() {}\nprint(1)\n}\n\(later)") == [
            .missingExpression(found: .token("func")), laterError,
        ])
    }

    @Test func `in the last function is reported at the end of the file`() {
        #expect(errors("func a() {}\nfunc b() {\n    if c {\n}") == [.unclosedBlock(found: .endOfFile)])
    }

    @Test func `leaves a function inside another to be reported on its own, and the outer one read to its end`() {
        let nested = "func a() {\n    func b() { x }\n    copy\n}\n"
        let expected = [ErrorCode.missingExpression(found: .token("func")), .missingCopiedName(found: .newline)]
        #expect(errors(nested + "func c() {}") == expected)

        // A brace missing further on, or in a function before it, changes nothing.
        #expect(errors(nested + "func c() {\n    if d {\n}") == expected + [.unclosedBlock(found: .endOfFile)])
        #expect(errors("func c() {\n    if d {\n}\n" + nested) == [.unclosedBlock(found: .token("func"))] + expected)
    }
}

/// Some numbers of statements that follow a brace, each statement on a line of its own.
private let statementRuns = [1, 2, 20].map { count in
    String(repeating: "    if c { print(1) } else { x = [2, 3] }\n", count: count)
}

struct `A '{' that is missing` {
    @Test(arguments: statementRuns)
    func `is one error, and its block is read up to the '}'`(statements: String) {
        let functions = [
            "func g()\n\(statements)}",
            "func g() -> Int\n\(statements)}",
            "func g() print(1)\n\(statements)}",
            "func g() {\n    if c\n\(statements)    }\n\(statements)}",
            "func g() {\n    while c\n\(statements)    }\n\(statements)}",
            "func g() {\n    for x in xs\n\(statements)    }\n\(statements)}",
            "func g() {\n    if c { x = 1 } else\n\(statements)    }\n\(statements)}",
            "func g() {\n    unsafe\n\(statements)    }\n\(statements)}",
            "func g() {\n    let n = unsafe\n\(statements)    }\n\(statements)}",
            "func g() {\n    when e {\n    .a\n    1 }\n    .b { 2 }\n    }\n\(statements)}",
        ]
        for function in functions {
            let (file, diagnostics) = parseSource("\(function)\n\(later)")
            #expect(diagnostics.count == 2, "\(function)")
            #expect(diagnostics.last?.code == laterError)
            #expect(file.declarations.map(\.name) == ["g"] + laterNames)
        }
    }

    // An arm that starts with a `.` on a line of its own could go on from the subject.
    @Test(arguments: statementRuns, [
        ".a { 1 }", ".a { 1 }\n    .b { 2 }", ".a(n) where n > 0 { f(n) }\n    .b,\n    .c { 2 }\n    else { 3 }",
        "else { 1 }",
        // An arm after the first starts with any pattern, and a body may hold a case or a block of its own.
        ".some(x) { f(x) }\n    maxHp { f() }", ".a { 1 }\n    2 { 2 }", ".a { 1 }\n    E.b(\n        n\n    ) { 2 }",
        ".a { .red }", ".a {\n    .red\n    }", ".a { if c { 1 } else { 2 } }", ".a { unsafe { f() } }",
        ".a { when e { .b { 1 } } }",
        // A body's second statement may start further right, and its `}` may end a line.
        ".a { f(); g() }", ".a { x = 1; y = 2 }\n    .b { 2 }", "else { f(); g() }", ".a {\n    f(); g()\n    }",
        ".a { f()\n        g() }", ".a {\n    f() }\n    .b { 2 }", ".a {\n    let x = f()\n    g(x) }",
        ".a {}", ".a {\n    }\n    .b { 2 }",
    ])
    func `of a 'when' is one error, at its first arm`(statements: String, arms: String) {
        for subject in ["e", "&e.state", "f(1,\n    e)", "e\n    .state"] {
            let source = "func g() {\n    when \(subject)\n    \(arms)\n    }\n\(statements)}\n\(later)"
            let (file, diagnostics) = parseSource(source)
            let firstToken = arms.hasPrefix("else") ? "else" : "."
            #expect(diagnostics.map(\.code) == [.missingBlock(found: .token(firstToken)), laterError], "\(source)")
            #expect(file.declarations.map(\.name) == ["g"] + laterNames)
        }
    }

    @Test(arguments: [
        "when e\n    .state {\n    .a { 1 }\n    .b { 2 }\n    }\n    print(1)",
        "when e\n    .state {\n    .a { 1 }\n    }", "when e\n    .state {\n    else { 1 }\n    }",
        // The first arm starts with any pattern, and may take several lines.
        "when e\n    .count {\n    1 { 1 }\n    2 { 2 }\n    }", "when e\n    .count {\n    maxHp { 1 }\n    }",
        "when e\n    .next {\n    true { 1 }\n    .some(x) { 2 }\n    }", "when e\n    .state {\n    E.a { 1 }\n    }",
        "when e\n    .state {\n    E.a(\n    n\n    )\n    where n > 0 { 1 }\n    }",
        "when e\n    .state {\n    E.for,\n    E.if { 1 }\n    }",
        "when e\n    .count {\n    n where if c { true } else { false } { 1 }\n    2 { 2 }\n    }",
        // What follows the `when` starts with a `.` of its own, or its subject holds blocks.
        "let r = (when e\n    .state { .a { 1 } .b { 2 } }\n    .hp)",
        "when if a\n    .ready { .x } else { .y } {\n    .x { 1 }\n    .y { 2 }\n    }",
    ])
    func `isn't found in a 'when' whose subject goes on in the next line`(match: String) {
        #expect(errors("func g() {\n    \(match)\n}\n}") == [.unmatchedBrace])
    }

    // The first arm lacks its `{` before a case, or a `}` too many comes before or in it.
    @Test(arguments: [
        ("    -1 .red }\n", 4), ("    .a .red }\n", 4), ("}\n        1 { 1 }\n", 4),
        ("    1,\n}\n        2 { 1 }\n", 5),
    ])
    func `isn't found in a 'when' whose arms go wrong at the first`(arm: String, line: Int) {
        let source = "func g() {\n    when e\n        .state {\n    \(arm)        .b { 2 }\n    }\n}"
        #expect(parseSource(source).diagnostics.first?.range?.start.line == line)
    }

    // The parser reads no `nil` yet, nor an `if` with more than one condition, so only what is said of the `{` counts.
    @Test func `of a 'when' is told by an arm that starts with 'nil', and not by the conditions of an 'if'`() {
        for arms in [".some(x) { f(x) }\n    nil { 1 }", ".some(x) { if a, b { f(x) } }"] {
            let lacking = parseSource("func g() {\n    when e\n    \(arms)\n    }\n}").diagnostics
            #expect(lacking.first?.code == .missingBlock(found: .token(".")))
        }
        let complete = parseSource("func g() {\n    when e\n    .next {\n    nil { 1 }\n    }\n}\n}").diagnostics
        #expect(complete.last?.code == .unmatchedBrace)
        #expect(!complete.contains { $0.code == .missingBlock(found: .token(".")) })
    }

    @Test func `isn't found in a 'when' that a '}' in a pattern cuts off`() {
        let source = "func g() {\n    when e\n    .state {\n    .a(\n    n\n}\n    ) { 1 }\n    .b { 2 }\n    }\n}"
        #expect(parseSource(source).diagnostics.first?.code == .unclosedArguments(found: .newline))
    }

    // The `}` of the first arm closes the block of all of them then.
    @Test(arguments: [
        (".a\n    1 }", FoundToken.newline), (".a\n    f(1)\n    }", .newline), ("1 f(1) }", .token("f")),
        ("E.a(\n    n\n    ) f(1)\n    f(2) }", .token("f")), ("2, 3\n        f(1)\n        f(2)\n    }", .newline),
        ("E.a(\n    n\n    ) f(1)\n    f(2)\n    }", .token("f")), ("1 let x = 2\n    f(x) }", .token("let")),
    ], ["", "\n    .b { 2 }", "\n    2 { 2 }"])
    func `of the first arm is found there, where the subject of the 'when' goes on in the next line`(
        arm: (source: String, found: FoundToken),
        others: String,
    ) {
        let match = "when e\n    .state {\n    \(arm.source)\(others)\n    }"
        let diagnostics = parseSource("func g() {\n    \(match)\n}").diagnostics
        #expect(diagnostics.map(\.code) == [.missingBlock(found: arm.found)])
        #expect(diagnostics.first?.range?.start.line == (arm.source.hasPrefix("E") ? 6 : 4))
    }

    @Test func `leaves the errors inside its block to be reported`() {
        #expect(errors("func g()\n    let = 1\n    copy\n}\nfunc h() {}") == [
            .missingBlock(found: .newline),
            .missingBindingName(found: .token("=")),
            .missingCopiedName(found: .newline),
        ])
    }

    @Test(arguments: [
        ("struct S {\n    func a()\n        print(1)\n        print(2)\n    }\n    func b() {}\n}", "S"),
        ("struct S {\n    deinit\n        print(1)\n        print(2)\n    }\n    func b() {}\n}", "S"),
        ("enum E\n    case a, b\n    case c\n    func f() {}\n}", "E"),
        // A struct may leave its body out, so what shows that one is there is indented, or can stand only in a type.
        ("struct S(var x: Int)\n    func a() {}\n    func b() {}\n}", "S"),
        ("struct S\n    extern(c) func a()\n}", "S"),
        ("struct S(var x: Int)\nfunc a() {}\nmutating func b() { x = 1 }\nfunc c() {}\n}", "S"),
        ("struct S: ~Copyable\nfunc a() { f(self) }\n}", "S"), ("struct S\ndeinit { f() }\n}", "S"),
    ])
    func `in a type is one error, and the type holds the members after it`(type: String, name: String) {
        let (file, diagnostics) = parseSource("\(type)\n\(later)")
        #expect(diagnostics.map(\.code) == [.missingBlock(found: .newline), laterError])
        #expect(file.declarations.map(\.name) == [name] + laterNames)
    }

    @Test func `of a file's 'static if' is one error, and the branch holds what follows`() {
        let (file, diagnostics) = parseSource("static if a\n    func f() {}\n    struct S\n}\n\(later)")
        #expect(diagnostics.map(\.code) == [.missingBlock(found: .newline), laterError])
        #expect(file.items.count == 1 + laterNames.count)
    }

    @Test(arguments: [
        // Nothing is left for the block to hold.
        ("func f() -> Int\n}", [ErrorCode.missingBlock(found: .newline), .unmatchedBrace]),
        // Something else stands before the `{`.
        ("func f() throws { copy } }", [.missingBlock(found: .token("throws")), .unmatchedBrace]),
        // A declaration stands in no function.
        ("func f() -> Int\nfunc g() {} }", [.missingBlock(found: .newline), .unmatchedBrace]),
        // The `}` was reported before.
        ("}\nfunc f() {\n    if c\n    x = 1\n}\nfunc g() {}", [.unmatchedBrace, .missingBlock(found: .newline)]),
        ("func f() {} }\nfunc g() {\n    if c\n    x = 1\n}", [.unmatchedBrace, .missingBlock(found: .newline)]),
    ])
    func `isn't blamed for a '}' too many that belongs elsewhere`(source: String, expected: [ErrorCode]) {
        #expect(errors(source) == expected)
    }
}

struct `A '}' too many` {
    @Test(arguments: statementRuns, [
        "if c { x = 1 } }", "while c { x = 1 }\n    }", "when e {\n    .a { 1 } }\n    }",
        "if c { 1 } } else { 2 }", "}", "}\n    static if a { x = 1 }",
    ])
    func `is one error, and the function ends with its own '}'`(statements: String, line: String) {
        let (file, diagnostics) = parseSource("func g() {\n    \(line)\n\(statements)}\n\(later)")
        #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
        #expect(file.declarations.map(\.name) == ["g"] + laterNames)
    }

    @Test func `at the end of a function is one error`() {
        let (file, diagnostics) = parseSource("func g() {\n    print(1)\n} }\n\(later)")
        #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
        #expect(file.declarations.map(\.name) == ["g"] + laterNames)
    }

    @Test(arguments: statementRuns)
    func `in a method leaves the methods after it in their type`(statements: String) {
        let source = "struct S {\n    func a() {\n        if c {} }\n\(statements)    }\n    func b() {}\n}\n\(later)"
        #expect(errors(source) == [.unmatchedBrace, laterError])
        #expect(memberNames(source) == ["a", "b"])
    }

    // What follows the `}` can stand only in a type, so the type goes on after it.
    @Test(arguments: [
        "mutating func b() {}", "static func b() {}", "consuming func b() {}", "func b() { f(self) }",
        "func b() -> Self { x }",
    ])
    func `after a method's own leaves the methods after it in their type`(method: String) {
        let source = "struct S {\nfunc a() {} }\nfunc c() {}\n\(method)\n}\n\(later)"
        #expect(errors(source) == [.unmatchedBrace, laterError])
        #expect(memberNames(source) == ["a", "c", "b"])
    }

    @Test(arguments: ["func b() {}", "extern(c) func b()"], [1, 2, 20])
    func `leaves the methods after it in their type where they are indented in it`(method: String, count: Int) {
        // The `}` stands on a line of its own, or after a method's.
        let methods = String(repeating: "    \(method)\n", count: count)
        for start in ["struct S {\n    func a() {}\n    }\n", "  struct S {\n    func a() {} }\n"] {
            let (file, diagnostics) = parseSource("\(start)\(methods)}\n\(later)")
            #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
            #expect(diagnostics.first?.range?.start.line == (start.hasSuffix("    }\n") ? 3 : 2))
            #expect(file.declarations.map(\.name) == ["S"] + laterNames)
        }
    }

    @Test(arguments: [
        // A function in the type's column shows that the type has ended, whatever comes after it.
        ("func g() {}", ["g"]), ("func g() {}\n    func n() {}", ["g", "n"]),
        // A function that starts no line, or stands in a block, isn't indented in the type.
        ("func g() {}; func n() {}", ["g", "n"]), ("static if a {\n    func n() {}\n}", [nil]),
    ])
    func `leaves a function out of a type that it isn't indented in`(functions: String, names: [String?]) {
        for type in ["struct S(var x: Int)", "struct S {\n    func a() {}\n}"] {
            let (file, diagnostics) = parseSource("\(type)\n\(functions)\n}\n\(later)")
            #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
            #expect(file.items.count == 1 + names.count + laterNames.count)
            #expect(file.declarations.map(\.name) == ["S"] + names.compactMap(\.self) + laterNames)
        }
    }

    @Test func `is what makes the indentation count`() {
        // The last function's missing body makes the parser look at the file's braces, which all have their pairs.
        let source = "struct S(var x: Int)\n    func a() {}\nstruct T {\n}\n    func b() {}\nfunc c()"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.map(\.code) == [.missingBlock(found: .endOfFile)])
        #expect(file.declarations.map(\.name) == ["S", "a", "T", "b", "c"])
    }

    @Test func `in an enum leaves the cases after it in the enum`() {
        let (file, diagnostics) = parseSource("enum E {\n    case a }\n    case b\n    func f() {}\n}\n\(later)")
        #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
        guard case .enumeration(let type)? = file.declarations.first?.kind else {
            Issue.record("expected an enum")
            return
        }
        #expect(type.cases.map(\.identifier.text) == ["a", "b"])
        #expect(type.members.map(\.name) == ["f"])
    }

    @Test func `after a function leaves it out of the type before it`() {
        let (file, diagnostics) = parseSource("struct S {\n    func a() {}\n}\nfunc g() { f(x.self) } }\n\(later)")
        #expect(diagnostics.map(\.code) == [.unmatchedBrace, laterError])
        #expect(file.declarations.map(\.name) == ["S", "g"] + laterNames)
    }

    // In a function, what can stand only in a type is misplaced, and says nothing of the type before.
    @Test(arguments: [
        ("when e {\n    case .a { 1 }\n    case .b { 2 }\n    }", 2), ("enum F {\n    case a\n    case b\n    }", 1),
        ("mutating func n() {}", 1),
    ])
    func `is found after a function that holds a member of a type`(misplaced: String, count: Int) {
        let before = "enum E {\n    case a, b\n}\nfunc f() {\n    \(misplaced)\n}\nfunc g() {\n"
        for (line, expected) in [
            ("if c {} }", ErrorCode.unmatchedBrace), ("if c\nf() }", .missingBlock(found: .newline)),
        ] {
            let diagnostics = parseSource("\(before)\(line)\nf()\n}").diagnostics
            #expect(diagnostics.count == count + 1)
            #expect(diagnostics.last?.code == expected)
            #expect(diagnostics.last?.range?.start.line == before.count(where: \.isNewline) + 1)
        }
    }

    // The members of these types are indented, or there are none, so a function in the type's column is no method.
    @Test(arguments: [
        "enum E {\n    case a\n}", "struct S(var x: Int) {\n    func a() {}\n}", "struct S { func a() {} }",
        "struct S {\n}",
    ])
    func `is found after a function that names 'self' below a complete type`(type: String) {
        let before = "\(type)\nfunc f() { print(self) }\nfunc g() -> Self {\n"
        for (line, expected) in [
            ("if c {} }", ErrorCode.unmatchedBrace), ("if c\nf() }", .missingBlock(found: .newline)),
        ] {
            let diagnostics = parseSource("\(before)\(line)\nf()\n}").diagnostics
            #expect(diagnostics.map(\.code) == [expected])
            #expect(diagnostics.first?.range?.start.line == before.count(where: \.isNewline) + 1)
        }
    }

    // Who indents the statements of a function indents a type's methods too.
    @Test(arguments: ["struct S(var x: Int)", "struct S"])
    func `is found after an indented function that names 'self' in the column of a type`(type: String) {
        for signature in ["func f()", "func f(x: Self) -> Self"] {
            let source = "\(type)\n\(signature) {\n    if c { g(self) }\n    self.go()\n}\nfunc g() {}\n}"
            let diagnostics = parseSource(source).diagnostics
            #expect(diagnostics.map(\.code) == [.unmatchedBrace])
            #expect(diagnostics.first?.range?.start.line == source.count(where: \.isNewline) + 1)
        }

        // Where the function lacks its own `{`, that is the error.
        let lacking = parseSource("\(type)\nfunc f()\n    self.go()\n    x = 1\n}\nfunc g() {}").diagnostics
        #expect(lacking.map(\.code) == [.missingBlock(found: .newline)])
        #expect(lacking.first?.range?.start.line == 2)
    }

    @Test func `is found in a 'static if' that a function comes before, though it holds nothing first`() {
        let source = "func f() {\n    x = 1\n}\nstatic if c {\n    static if d {\n}\n        func a() {}\n    }\n}"
        let diagnostics = parseSource(source).diagnostics
        #expect(diagnostics.map(\.code) == [.unmatchedBrace])
        #expect(diagnostics.first?.range?.start.line == 9)
    }

    // A type that goes on past a function has its `}` before another type or a `static if` begins.
    @Test(arguments: [
        "struct T {\n    func a() {}\n}", "struct T", "enum T {\n    case a\n}", "static if c {\n    func a() {}\n}",
    ])
    func `is found past a type or a 'static if', though a function before it names 'self'`(next: String) {
        for type in ["struct S(var x: Int)", "struct S {\nfunc z() {}\n}"] {
            let source = "\(type)\nfunc f(x: Self) { g(self) }\n\(next)\nfunc g() {\n    if c {} }\n    h()\n}"
            let diagnostics = parseSource(source).diagnostics
            #expect(diagnostics.map(\.code) == [.unmatchedBrace])
            #expect(diagnostics.first?.range?.start.line == source.count(where: \.isNewline) - 1)
        }
    }

    @Test func `is found in a type whose methods and their statements stand in its own column`() {
        let source = "struct S(var x: Int)\nfunc f() {\nself.go()\n}\nfunc g() {}\n}"
        #expect(errors(source) == [.missingBlock(found: .newline)])

        // The type's other methods show its style where it has a body.
        let methods = "struct S {\nfunc z() {} }\nfunc f() {\n    self.go()\n}\nfunc g() {}\n}"
        #expect(parseSource(methods).diagnostics.first?.range?.start.line == 2)
    }

    // No function or type holds a `static if` of declarations, so what one holds belongs to nothing above it.
    @Test(arguments: [
        "struct S(var x: Int)", "struct S {\n    func z() {}\n}", "enum S {\n    case a\n}", "func s() {\n    f(1)\n}",
    ], [
        // A `{` is missing.
        ("static if c\n    func a() {}\n    func b() {}\n}", "{", 0),
        ("static if c {\n    func a() {}\n} else\n    func b() {}\n    func d() {}\n}", "{", 2),
        ("static if c\n    struct T(var x: Int)\n    func b() {}\n}", "{", 0),
        // A `}` is missing, and the next declaration shows it.
        ("static if c {\n    func a() {\n        if d {\n    }\n    func b() {}\n}", "", 4),
        // A `}` is one too many, and is found where it leaves one without a `{`, at the end.
        ("static if c {\n    func a() {} }\n    func b() {}\n}", "}", 3),
        ("static if c {\n    mutating func a() {} }\n    static func b() {}\n}", "}", 3),
        ("static if c {\n    func a() { self } }\n    func b() { self }\n}", "}", 3),
        ("static if c {\n    func a() {}\n    struct T(var x: Int) }\n    func b() {}\n}", "}", 4),
    ])
    func `is found in a 'static if' below a complete declaration, however deep it lies`(
        above: String,
        conditional: (source: String, brace: String, line: Int),
    ) {
        for depth in 0...3 {
            // Put the `static if` into others, indented in them.
            var source = conditional.source
            for _ in 0..<depth {
                source = "static if w {\n    \(source.replacing("\n", with: "\n    "))\n}"
            }
            let start = "\(above)\n\n"
            let diagnostics = parseSource("\(start)\(source)\nfunc main() {}").diagnostics

            // Any `}` too many is found at the last one of the outermost.
            let expected: ErrorCode = switch conditional.brace {
            case "{":
                .missingBlock(found: .newline)
            case "}":
                .unmatchedBrace
            default:
                .unclosedBlock(found: .token("func"))
            }
            #expect(diagnostics.map(\.code) == [expected], "\(depth)")
            let line = conditional.line + (conditional.brace == "}" ? 2 * depth : depth)
            #expect(diagnostics.first?.range?.start.line == start.count(where: \.isNewline) + 1 + line)
        }
    }

    // A line in the type's column shows that the type has ended, though the line begins no declaration.
    @Test(arguments: ["protocol P {", "extension S {", "let x = 1", "import C"])
    func `is found below a line that isn't indented in the type above it`(line: String) {
        for type in ["struct S(var x: Int)", "struct S {\n    func z() {}\n}"] {
            let source = "\(type)\n\(line)\n    func a() {} \(line.hasSuffix("{") ? "}" : "")\n    func b() {}\n}"
            let diagnostics = parseSource(source).diagnostics
            let word = String(line.prefix { $0.isLetter })
            #expect(diagnostics.map(\.code) == [
                .missingDeclaration(keywords: .inFile, found: .token(word)), .unmatchedBrace,
            ])
            #expect(diagnostics.last?.range?.start.line == source.count(where: \.isNewline) + 1)
        }
    }

    @Test func `leaves lines that no function lost to be reported one by one`() {
        #expect(errors("struct S {\n    let x = 1\n    let y = 2\n}\nfunc f() {} }") == [
            .missingDeclaration(keywords: .inType, found: .token("let")),
            .missingDeclaration(keywords: .inType, found: .token("let")),
            .unmatchedBrace,
        ])
    }
}

/// The names of the members of the struct that `source` starts with.
private func memberNames(_ source: String) -> [String?] {
    guard case .structure(let type)? = parseSource(source).file.declarations.first?.kind else {
        Issue.record("expected a struct")
        return []
    }
    return type.members.map(\.name)
}
