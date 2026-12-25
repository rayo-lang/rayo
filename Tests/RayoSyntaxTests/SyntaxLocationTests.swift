import RayoSource
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct SyntaxLocationTests {
    @Test func `a standalone unsafe block is an expression covering the keyword and braces`() throws {
        let (file, diagnostics) = parseSource("func f() { unsafe { return } }")
        #expect(diagnostics.isEmpty)
        let expression = try #require(file.firstFunctionBody?.singleExpression)
        guard case .unsafeBlock = expression.kind else {
            Issue.record("Expected an unsafe block")
            return
        }
        #expect(file.source.text(at: expression.location) == "unsafe { return }")
    }

    @Test(arguments: ["if a { 1 } else { 2 }", "if a { 1 } else if b { 2 }"])
    func `an if that starts a statement is an expression covering its condition and branches`(text: String) throws {
        let (file, diagnostics) = parseSource("func f() { \(text) }")
        #expect(diagnostics.isEmpty)
        let expression = try #require(file.firstFunctionBody?.singleExpression)
        guard case .if = expression.kind else {
            Issue.record("Expected an if")
            return
        }
        #expect(file.source.text(at: expression.location) == text)
    }

    @Test func `source text preserves grouping, comments, spacing and line endings`() throws {
        let expression = "((0xFF  + /* π */\r\n\t1_000))"
        let (file, diagnostics) = parseSource("func f() { \(expression) }")
        #expect(diagnostics.isEmpty)
        let value = try #require(file.firstFunctionBody?.singleExpression)
        #expect(file.source.text(at: value.location) == expression)
    }

    @Test func `nested parentheses belong to the base expression and leave its identifier intact`() throws {
        let source = "func f() { ((player)).state }"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.isEmpty)
        guard case .name(.explicit(let base), let member)? = file.firstFunctionBody?.singleExpression?.kind else {
            Issue.record("Expected a qualified name")
            return
        }

        guard case .parenthesized(let inner) = base.kind,
              case .parenthesized(let name) = inner.kind else {
            Issue.record("Expected two separate pairs of parentheses")
            return
        }

        let identifier = try #require(name.unqualifiedName)
        #expect(file.source.text(at: base.location) == "((player))")
        #expect(file.source.text(at: inner.location) == "(player)")
        #expect(name.location == identifier.location)
        #expect(file.source.text(at: identifier.location) == "player")
        #expect(identifier.location.start.offset == base.location.start.offset + 2)
        #expect(identifier.location.end.offset == base.location.end.offset - 2)
        #expect(member.text == "state")
    }

    @Test func `a name keeps its identifier separate from its qualification`() throws {
        let source = "func f() { use(state, .idle, getPlayer().state.health) }"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.isEmpty)
        guard case .call(_, let arguments)? = file.firstFunctionBody?.singleExpression?.kind else {
            Issue.record("Expected a call")
            return
        }

        try #require(arguments.count == 3)
        guard case .name(.unqualified, let local) = arguments[0].value.kind,
              case .name(.implicit, let implicit) = arguments[1].value.kind,
              case .name(.explicit(let base), let field) = arguments[2].value.kind,
              case .name(.explicit(let receiver), let member) = base.kind else {
            Issue.record("Expected a local, an implicit member and a chain of explicit members")
            return
        }

        #expect([local, implicit, member, field].map(\.text) == ["state", "idle", "state", "health"])
        #expect(file.source.text(at: arguments[1].value.location) == ".idle")
        #expect(file.source.text(at: implicit.location) == "idle")
        #expect(file.source.text(at: receiver.location) == "getPlayer()")
        #expect(file.source.text(at: base.location) == "getPlayer().state")
        #expect(file.source.text(at: field.location) == "health")
    }

    @Test func `a declaration and its name keep their file and distinct endpoints`() throws {
        let source = "\r\nextern(c) func read()"
        let input = SourceFile(id: .init(index: 3), bytes: Array(source.utf8))
        let (parsed, diagnostics) = input.parse()
        #expect(diagnostics.isEmpty)
        let file = try #require(parsed)
        let declaration = try #require(file.declarations.first)
        let identifier = try #require(declaration.identifier)

        #expect(declaration.location.file.index == 3)
        #expect(declaration.location.start.line == 2)
        #expect(declaration.location.start.column == 1)
        #expect(declaration.location.start.offset == 2)
        #expect(declaration.location.end.offset == source.utf8.count)

        #expect(identifier.location.file == declaration.location.file)
        #expect(identifier.location.start.column == 16)
        #expect(identifier.location.end.column == 20)
        #expect(file.source.text(at: identifier.location) == "read")
    }

    @Test func `grouped cases cover their own payload but share no tokens`() throws {
        let (file, diagnostics) = parseSource("enum E { case data(Int, ok: Bool), empty }")
        #expect(diagnostics.isEmpty)
        let declaration = try #require(file.declarations.first)
        guard case .enumeration(let type) = declaration.kind else {
            Issue.record("Expected an enum")
            return
        }

        #expect(type.cases.map { file.source.text(at: $0.location) } == ["data(Int, ok: Bool)", "empty"])
        #expect(type.cases.map { file.source.text(at: $0.identifier.location) } == ["data", "empty"])
        #expect(file.source.text(at: declaration.location) == "enum E { case data(Int, ok: Bool), empty }")

        let payload = try #require(type.cases.first?.payload)
        #expect(payload.map { file.source.text(at: $0.location) } == ["Int", "ok: Bool"])
        let label = try #require(payload.last?.label)
        #expect(file.source.text(at: label.location) == "ok")
    }

    @Test func `declarations include modifiers and bodies while identifiers cover only names`() throws {
        let source = "struct S(let x: Int) { static func f(_ y: Int) { let z = y } }"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.isEmpty)
        let declaration = try #require(file.declarations.first)
        let member = try #require(declaration.members.first)
        guard case .structure(let type) = declaration.kind,
              case .function(let function) = member.kind,
              case .body(let body) = function.implementation,
              case .declaration(_, let bindings)? = body.statements.first?.kind else {
            Issue.record("Expected a struct with a method and a local binding")
            return
        }

        func text(_ node: some SyntaxNode) -> String {
            file.source.text(at: node.location)
        }

        #expect(text(declaration) == source)
        #expect(text(try #require(type.fields.first)) == "let x: Int")
        #expect(text(member) == "static func f(_ y: Int) { let z = y }")
        #expect(text(function.identifier) == "f")
        #expect(text(try #require(function.parameters.first)) == "_ y: Int")
        #expect(text(try #require(bindings.first)) == "z = y")
    }
}
