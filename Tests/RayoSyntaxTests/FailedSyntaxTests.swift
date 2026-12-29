import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// The text of `source` that the parser's failed declaration `declaration` covers.
private func covered(by declaration: Declaration, in source: String) -> String {
    let bytes = Array(source.utf8)
    return String(decoding: bytes[declaration.location.start.offset..<declaration.location.end.offset], as: UTF8.self)
}

struct FailedSyntaxTests {
    @Test(arguments: [
        ("func f(x) {\n    print(1)\n}", FailedDecl.Kind.function, "f" as String?, "func f(x) {\n    print(1)\n}"),
        ("func (", .function, nil, "func ("),
        ("struct S(var x Int)", .type, "S", "struct S(var x Int)"),
        ("struct", .type, nil, "struct"),
        ("enum E", .type, "E", "enum E"),
        ("enum { case a }", .type, nil, "enum { case a }"),
        ("extern(c) func f(x) -> Int", .externalFunction, "f", "extern(c) func f(x) -> Int"),
        ("extern c func f()", .externalFunction, "f", "extern c func f()"),
        ("extern c) func f(a: Int) -> Int", .externalFunction, "f", "extern c) func f(a: Int) -> Int"),
        ("extern(c func f(a: Int)", .externalFunction, "f", "extern(c func f(a: Int)"),
        ("extern() static func f()", .externalFunction, "f", "extern() static func f()"),
        ("extern c func (a: Int)", .externalFunction, nil, "extern c func (a: Int)"),
        ("extern c", .externalFunction, nil, "extern c"),
        ("extern(c) f()", .externalFunction, nil, "extern(c) f()"),
        // One that has more after it on its line fails with all of the line.
        ("func f() {} func h() {}", .function, "f", "func f() {} func h() {}"),
        ("extern(c) func f(a: Int)) -> Int", .externalFunction, "f", "extern(c) func f(a: Int)) -> Int"),
        ("struct S let a: Int, let b: Int)", .type, "S", "struct S let a: Int, let b: Int)"),
        ("struct S(let a: Int)) {\n    func f() {}\n}", .type, "S", "struct S(let a: Int)) {\n    func f() {}\n}"),
        ("enum E { case a } case b", .type, "E", "enum E { case a } case b"),
        ("deinit {} 1", .deinitializer, nil, "deinit {} 1"),
    ])
    func `a declaration that fails to parse stays in the tree, with its kind and the name it reached`(
        source: String,
        kind: FailedDecl.Kind,
        name: String?,
        coveredText: String,
    ) throws {
        let text = "func g() {}\n" + source
        let file = parseSource(text).file
        try #require(file.declarations.count == 2)
        guard case .failed(let failed) = file.declarations[1].kind else {
            Issue.record("expected a failed declaration, found \(file.declarations[1])")
            return
        }
        #expect((failed.kind, failed.name) == (kind, name))
        #expect(file.declarations[1].declaresType == (kind == .type))
        #expect(covered(by: file.declarations[1], in: text) == coveredText)
        // The declaration before it is parsed as usual.
        guard case .function(let function) = file.declarations[0].kind else {
            Issue.record("expected a function, found \(file.declarations[0])")
            return
        }
        #expect(function.name == "g")
    }

    @Test func `text that begins no declaration leaves nothing in the tree`() {
        let file = parseSource("let x = 1\nfunc g() {}").file
        #expect(file.declarations.map(\.name) == ["g"])
    }

    @Test func `a 'static if' with more after it on its line fails, and keeps the items of all its branches`() throws {
        let source = "static if a { func f() {} } else static if b { func g() {} } else { struct S } func h() {}"
        let file = parseSource(source).file
        guard case .failedStaticIf(let items)? = file.items.first else {
            Issue.record("expected a failed 'static if', found \(file.items)")
            return
        }
        #expect(file.items.count == 1)
        #expect(items.compactMap { if case .declaration(let declaration) = $0 { declaration.name } else { nil } }
            == ["f", "g", "S"])
    }

    @Test(arguments: ["let = 1", "print(1) 2", "x = )"])
    func `a statement that fails to parse leaves an error statement in its place`(statement: String) throws {
        let file = parseSource("func f() {\n    print(0)\n    \(statement)\n    print(2)\n}").file
        let statements = try #require(file.firstFunctionBody).statements
        try #require(statements.count == 3)
        guard case .error = statements[1].kind else {
            Issue.record("expected an error statement, found \(statements[1].kind)")
            return
        }
    }

    @Test(arguments: [
        ("let a = 3 $ 4", ["a"]), ("var a: Int = (1", ["a"]), ("let a, b = 1 2", ["a", "b"]),
        ("let a, = 1", ["a"]), ("let = 1", []), ("print(1) 2", []), ("if ( {}", []),
        ("let a, b = 2, c = ), d", ["a", "b", "c"]), ("let a, b, = 1", ["a", "b"]),
    ])
    func `a statement that fails to parse keeps the names its 'let' or 'var' binds before the error`(
        statement: String, names: [String],
    ) throws {
        let file = parseSource("func f() {\n    \(statement)\n}").file
        let failed = try #require(file.firstFunctionBody?.statements.first)
        guard case .error(let boundNames) = failed.kind else {
            Issue.record("expected an error statement, found \(failed.kind)")
            return
        }
        #expect(boundNames == names)
    }
}
