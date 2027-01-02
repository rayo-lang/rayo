import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// The kind of `declaration` and the name it reached, as `struct S`, `func f` or `failed func`.
private func summary(of declaration: Declaration) -> String {
    let name = declaration.name.map { " \($0)" } ?? ""
    return switch declaration.kind {
    case .function(let function):
        switch function.implementation {
        case .body:
            "func" + name
        case .external:
            "extern func" + name
        }
    case .initializer:
        "init" + name
    case .deinitializer:
        "deinit" + name
    case .structure:
        "struct" + name
    case .enumeration:
        "enum" + name
    case .extension:
        "extension" + name
    case .failed(let failed):
        switch failed.kind {
        case .function:
            "failed func" + name
        case .externalFunction:
            "failed extern func" + name
        case .initializer:
            "failed init" + name
        case .deinitializer:
            "failed deinit" + name
        case .type:
            "failed type" + name
        case .misplacedFields,
            .misplacedCases:
            "misplaced " + declaration.names.joined(separator: ", ")
        }
    case .failedExtension:
        "failed extension" + name
    }
}

struct DeclarationTests {
    @Test func `a file keeps its declarations in source order, the failed ones among them`() {
        let file = parseSource("struct A\nfunc f() {}\nstruct B(var 1)\nfunc h(x) {}\nfunc g() {}\nstruct C").file
        #expect(file.declarations.map(summary(of:)) == [
            "struct A", "func f", "failed type B", "failed func h", "func g", "struct C",
        ])
    }

    @Test func `a function whose result type is missing leaves the declaration after it whole`() {
        let (file, diagnostics) = parseSource("func f() ->\n\nstatic func g() -> Int { 1 }")
        #expect(diagnostics.map(\.description) == ["1:12: error[E0109]: expected a type, found a newline"])
        #expect(file.declarations.map(summary(of:)) == ["failed func f", "func g"])
    }

    @Test func `a struct's body holds its members in source order, the failed ones among them`() throws {
        let file = parseSource("struct S {\n    func f() {}\n    struct T\n    func g(x) {}\n    func h() {} 1\n}").file
        guard case .structure(let structure)? = file.declarations.first?.kind else {
            Issue.record("expected a struct, found \(file.declarations)")
            return
        }
        #expect(structure.members.map(summary(of:)) == ["func f", "struct T", "failed func g", "failed func h"])
    }

    @Test(arguments: [
        // Each word before the declaration that begins none is an error, and the modifiers that a function takes stay.
        ("public static func f() {}", ["E0104"], "func f"),
        ("static public func f() {}", ["E0104"], "func f"),
        ("static internal func f() {}", ["E0104"], "func f"),
        ("public unsafe func f() {}", ["E0104", "E0104"], "func f"),
        ("internal struct S", ["E0104"], "struct S"),
        ("public init() {}", ["E0104"], "init"),
        ("private deinit {}", ["E0104"], "deinit"),
        // So is a modifier that the declaration doesn't take.
        ("static enum E { case a }", ["E0142"], "enum E"),
        ("public static struct S", ["E0104", "E0143"], "struct S"),
        ("consuming struct S", ["E0143"], "struct S"),
        ("extern(c) extension S {}", ["E0140"], "extension"),
        ("extern c init() {}", ["E0139"], "init"),
        // A keyword in place of an 'extern''s language begins no declaration.
        ("extern(struct) func f()", ["E0139"], "failed extern func f"),
        ("extern(init func f()", ["E0139"], "failed extern func f"),
        ("extern(c struct S", ["E0139"], "struct S"),
        // A field or a case where none can stand keeps its names, whatever comes before its keyword.
        ("let a = f(1, b), c: Int", ["E0104"], "misplaced a, c"),
        ("let a, b, c: Int", ["E0104"], "misplaced a, b, c"),
        ("public let a = 1", ["E0104"], "misplaced a"),
        ("static let a = 1", ["E0104"], "misplaced a"),
        ("private static var a: Int", ["E0104"], "misplaced a"),
        ("extern(c) var a: Int", ["E0104"], "misplaced a"),
        ("extern(var) let a = 1", ["E0104"], "misplaced a"),
        ("var", ["E0104"], "misplaced "),
        // So does one whose type or value has type arguments, which are no names of its own.
        ("var a: Map<Int, Foo>", ["E0104"], "misplaced a"),
        ("let a: Map<Int, Foo, Bar> = 1, b: Int", ["E0104"], "misplaced a, b"),
        ("let a = Map<Int, Foo>()", ["E0104"], "misplaced a"),
        ("var in: Map<Int, Foo>", ["E0104"], "misplaced "),
        // A tuple pattern names several.
        ("let (a, (b, _)), c: Int", ["E0104"], "misplaced a, b, _, c"),
        ("let (a, b): Map<Int, Foo> = f(), (c, d) = g()", ["E0104"], "misplaced a, b, c, d"),
    ])
    func `a declaration keeps what it declares after words it can't start with`(
        source: String,
        expected: [String],
        kept: String,
    ) {
        let (file, diagnostics) = parseSource("\(source)\nfunc g() {}")
        #expect(diagnostics.map(\.code.identifier) == expected)
        #expect(file.declarations.map(summary(of:)) == [kept, "func g"])
    }

    @Test(arguments: ["public 1", "hidden f()", "public", "unsafe static 1"])
    func `a word that no declaration follows leaves nothing`(source: String) {
        let (file, diagnostics) = parseSource("\(source)\nfunc g() {}")
        #expect(diagnostics.map(\.code.identifier) == ["E0104"])
        #expect(file.declarations.map(summary(of:)) == ["func g"])
    }

    @Test func `a function written 'static func' carries the modifier, at a file's top level and in a struct's body`() {
        let file = parseSource("static func f() {}\nstruct S {\n    static func g() {}\n    func h() {}\n}").file
        guard case .function(let topLevel)? = file.declarations.first?.kind,
              case .structure(let structure)? = file.declarations.last?.kind else {
            Issue.record("expected a function and a struct, found \(file.declarations)")
            return
        }
        let functions = [topLevel] + structure.members.compactMap { member -> FuncDecl? in
            if case .function(let function) = member.kind { function } else { nil }
        }
        #expect(functions.map(\.name) == ["f", "g", "h"])
        #expect(functions.map { $0.modifiers.map(\.kind) } == [[.static], [.static], []])
        #expect(functions[0].modifiers.map { [$0.location.start.column, $0.location.end.column] } == [[1, 7]])
    }

    @Test func `a modifier written twice is reported at its repeat, and kept once`() {
        let (file, diagnostics) = parseSource("struct S {\n    static static func f() {}\n}")
        #expect(diagnostics.map(\.description) == ["2:12: error[E0144]: 'static' is written more than once"])
        guard case .structure(let structure)? = file.declarations.first?.kind,
              case .function(let function)? = structure.members.first?.kind else {
            Issue.record("expected a struct with a function, found \(file.declarations)")
            return
        }
        #expect(function.modifiers.map(\.kind) == [.static])
    }

    @Test func `'mutating' and 'consuming' are modifiers of a function, as 'static' is`() {
        let source = "struct S {\n    mutating func f() {}\n    consuming func g() {}\n}\nmutating func h() {}"
        let file = parseSource(source).file
        guard case .structure(let structure)? = file.declarations.first?.kind,
              case .function(let topLevel)? = file.declarations.last?.kind else {
            Issue.record("expected a struct and a function, found \(file.declarations)")
            return
        }
        let functions = structure.members.compactMap { member -> FuncDecl? in
            if case .function(let function) = member.kind { function } else { nil }
        } + [topLevel]
        #expect(functions.map { $0.modifiers.map(\.kind) } == [[.mutating], [.consuming], [.mutating]])
    }

    @Test("'self' is a value, a place that '&', 'mutable', 'copy' and 'consume' take, and an assignment's target")
    func selfIsAPlace() {
        let source = "func f() {\n    self.hp -= 1\n    self = make()\n    g(&self, mutable self)\n    _ = copy self\n"
            + "    _ = consume self.item\n    _ = self.isAlive()\n}"
        #expect(parseSource(source).diagnostics == [])
    }

    @Test func `'Self' names a type, and a value that is called or whose member is taken`() throws {
        let file = parseSource("func f(_ a: Self) -> Self { Self.g(Self(x: 1)) }").file
        guard case .function(let function)? = file.declarations.first?.kind else {
            Issue.record("expected a function, found \(file.declarations)")
            return
        }
        #expect(function.parameters.map(\.type.spelling) == ["Self"])
        #expect(function.result?.spelling == "Self")
        guard case .body(let body) = function.implementation,
              case .call(let callee, let arguments) = try #require(body.singleExpression).kind,
              case .name(.explicit(let base), let method) = callee.kind,
              case .call(let made, _) = arguments[0].value.kind else {
            Issue.record("expected 'Self.g(Self(x: 1))', found \(function.implementation)")
            return
        }
        #expect(method.text == "g")
        #expect(base.unqualifiedName?.text == "Self")
        #expect(made.unqualifiedName?.text == "Self")
    }

    @Test func `a parameter's type says whether it borrows its argument, borrows it for change, or owns it`() throws {
        let file = parseSource("func f(_ a: &Int, b: mutable &[2 of Int], c: Bool) {}").file
        guard case .function(let function)? = file.declarations.first?.kind else {
            Issue.record("expected a function, found \(file.declarations)")
            return
        }
        #expect(function.parameters.map(\.convention) == [.borrowed, .mutable, nil])
        #expect(function.parameters.map(\.type.spelling) == ["Int", "[2 of Int]", "Bool"])
        #expect(function.parameters.map(\.spelledType) == ["&Int", "mutable &[2 of Int]", "Bool"])
    }

    @Test func `a pointer type is '*' and the pointee's type, which may be a pointer type too`() throws {
        let file = parseSource("func f(_ a: *Int, b: **Int, c: [2 of *Enemy]) -> *[2 of Int] { g() }").file
        guard case .function(let function)? = file.declarations.first?.kind else {
            Issue.record("expected a function, found \(file.declarations)")
            return
        }
        #expect(function.parameters.map(\.type.spelling) == ["*Int", "**Int", "[2 of *Enemy]"])
        guard case .pointer(.pointer(.named("Int", _), _), let range) = function.parameters[1].type else {
            Issue.record("expected a pointer to a pointer, found \(function.parameters[1].type)")
            return
        }
        #expect((range.start.column, range.end.column) == (22, 27))
        #expect(function.result?.spelling == "*[2 of Int]")
    }

    @Test(arguments: Keyword.allCases)
    func `a keyword label leaves the parameter name intact`(_ keyword: Keyword) throws {
        let (file, diagnostics) = parseSource("func f(\(keyword.rawValue) value: Int) {}")
        #expect(diagnostics.isEmpty)
        guard case .function(let function)? = file.declarations.first?.kind else {
            Issue.record("Expected a function")
            return
        }

        let parameter = try #require(function.parameters.first)
        #expect(parameter.label == keyword.rawValue)
        #expect(parameter.identifier.text == "value")
    }

    @Test func `an 'extern' function is its language, its name, its parameters and its result, with no body`() {
        let file = parseSource("extern(c) func memcpy(_ to: *UInt8, from: *UInt8, _ count: UInt) -> *UInt8").file
        guard case .function(let function)? = file.declarations.first?.kind,
              case .external(let language) = function.implementation else {
            Issue.record("expected an extern function, found \(file.declarations)")
            return
        }
        #expect(function.modifiers.map(\.kind) == [.extern])
        #expect(function.modifiers.map { file.source.text(at: $0.location) } == ["extern(c)"])
        #expect((language.text, function.name) == ("c", "memcpy"))
        #expect((language.location.start.column, language.location.end.column) == (8, 9))
        #expect(function.parameters.map(\.label) == [nil, "from", nil])
        #expect(function.parameters.map(\.spelledType) == ["*UInt8", "*UInt8", "UInt"])
        #expect(function.result?.spelling == "*UInt8")
    }

    @Test func `a repeated extern modifier reports the second occurrence and keeps the first language`() {
        let (file, diagnostics) = parseSource("extern(c) extern(d) func f()")
        #expect(diagnostics.map(\.code) == [.repeatedModifier(modifier: "extern")])
        #expect(diagnostics.compactMap(\.range).map { file.source.text(at: $0) } == ["extern(d)"])
        guard case .function(let function)? = file.declarations.first?.kind,
              case .external(let language) = function.implementation else {
            Issue.record("Expected an external function")
            return
        }

        #expect(function.modifiers.map(\.kind) == [.extern])
        #expect(language.text == "c")
    }

    @Test func `an 'extern' function may leave out its result`() {
        let file = parseSource("extern(c) func exit(_ status: CInt)\nfunc main() {}").file
        #expect(file.declarations.map(summary(of:)) == ["extern func exit", "func main"])
        guard case .function(let function)? = file.declarations.first?.kind,
              case .external = function.implementation else {
            Issue.record("expected an extern function, found \(file.declarations)")
            return
        }
        #expect(function.result?.spelling == nil)
    }

    @Test(arguments: [
        ("struct S", true), ("struct S(var x)", true), ("struct", true), ("func f() {}", false), ("func (", false),
        ("extern(c) func f()", false), ("extern(c) func (", false), ("extern c", false),
    ])
    func `a struct declares a type, and a function doesn't, whether or not it parsed`(
        source: String, declaresType: Bool,
    ) throws {
        let declaration = try #require(parseSource(source).file.declarations.first)
        #expect(declaration.declaresType == declaresType)
    }
}
