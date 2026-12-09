import RayoDiagnostics
import Testing
import RayoSyntax

/// The kind of `declaration` and the name it reached, as `struct S`, `func f` or `failed func`.
private func summary(of declaration: Declaration) -> String {
    let name = declaration.name.map { " \($0)" } ?? ""
    return switch declaration {
    case .function: "func" + name
    case .externFunction: "extern func" + name
    case .structure: "struct" + name
    case .failed(let failed):
        switch failed.parts {
        case .function: "failed func" + name
        case .externFunction: "failed extern func" + name
        case .structure: "failed struct" + name
        }
    }
}

struct DeclarationTests {
    @Test func `a file keeps its declarations in source order, the failed ones among them`() {
        let file = Parser.parse("struct A\nfunc f() {}\nstruct B(var 1)\nfunc h(x) {}\nfunc g() {}\nstruct C").file
        #expect(file.declarations.map(summary(of:)) == [
            "struct A", "func f", "failed struct B", "failed func h", "func g", "struct C",
        ])
    }

    @Test func `a struct's body holds its members in source order, the failed ones among them`() throws {
        let file = Parser.parse("struct S {\n    func f() {}\n    struct T\n    func g(x) {}\n}").file
        guard case .structure(let structure)? = file.declarations.first else {
            Issue.record("expected a struct, found \(file.declarations)")
            return
        }
        #expect(structure.members.map(summary(of:)) == ["func f", "struct T", "failed func g"])
    }

    @Test func `a function written 'static func' carries the modifier, at a file's top level and in a struct's body`() {
        let file = Parser.parse("static func f() {}\nstruct S {\n    static func g() {}\n    func h() {}\n}").file
        guard case .function(let topLevel)? = file.declarations.first,
              case .structure(let structure)? = file.declarations.last else {
            Issue.record("expected a function and a struct, found \(file.declarations)")
            return
        }
        let functions = [topLevel] + structure.members.compactMap { member -> FuncDecl? in
            if case .function(let function) = member { function } else { nil }
        }
        #expect(functions.map(\.name) == ["f", "g", "h"])
        #expect(functions.map { $0.modifiers.map(\.kind) } == [[.static], [.static], []])
        #expect(functions[0].modifiers.map { [$0.range.start.column, $0.range.end.column] } == [[1, 7]])
    }

    @Test func `a modifier written twice is reported at its repeat, and kept once`() {
        let (file, diagnostics) = Parser.parse("struct S {\n    static static func f() {}\n}")
        #expect(diagnostics.map(\.description) == ["2:12: error[E0144]: 'static' is written more than once"])
        guard case .structure(let structure)? = file.declarations.first,
              case .function(let function)? = structure.members.first else {
            Issue.record("expected a struct with a function, found \(file.declarations)")
            return
        }
        #expect(function.modifiers.map(\.kind) == [.static])
    }

    @Test func `'mutating' and 'consuming' are modifiers of a function, as 'static' is`() {
        let source = "struct S {\n    mutating func f() {}\n    consuming func g() {}\n}\nmutating func h() {}"
        let file = Parser.parse(source).file
        guard case .structure(let structure)? = file.declarations.first,
              case .function(let topLevel)? = file.declarations.last else {
            Issue.record("expected a struct and a function, found \(file.declarations)")
            return
        }
        let functions = structure.members.compactMap { member -> FuncDecl? in
            if case .function(let function) = member { function } else { nil }
        } + [topLevel]
        #expect(functions.map { $0.modifiers.map(\.kind) } == [[.mutating], [.consuming], [.mutating]])
    }

    @Test("'self' is a value, a place that '&', 'mutable', 'copy' and 'consume' take, and an assignment's target")
    func selfIsAPlace() {
        let source = "func f() {\n    self.hp -= 1\n    self = make()\n    g(&self, mutable self)\n    _ = copy self\n"
            + "    _ = consume self.item\n    _ = self.isAlive()\n}"
        #expect(Parser.parse(source).diagnostics == [])
    }

    @Test func `'Self' names a type, and a value that is called or whose member is taken`() throws {
        let file = Parser.parse("func f(_ a: Self) -> Self { Self.g(Self(x: 1)) }").file
        guard case .function(let function)? = file.declarations.first else {
            Issue.record("expected a function, found \(file.declarations)")
            return
        }
        #expect(function.parameters.map(\.type.spelling) == ["Self"])
        #expect(function.result?.spelling == "Self")
        guard case .call(let callee, let arguments) = try #require(function.body.singleExpression).kind,
              case .member(let base, "g", _) = callee.kind, case .name("Self") = base.kind,
              case .call(let made, _) = arguments[0].value.kind, case .name("Self") = made.kind else {
            Issue.record("expected 'Self.g(Self(x: 1))', found \(function.body)")
            return
        }
    }

    @Test func `a parameter's type says whether it borrows its argument, borrows it for change, or owns it`() throws {
        let file = Parser.parse("func f(_ a: &Int, b: mutable &[2 of Int], c: Bool) {}").file
        guard case .function(let function)? = file.declarations.first else {
            Issue.record("expected a function, found \(file.declarations)")
            return
        }
        #expect(function.parameters.map(\.convention) == [.borrowed, .mutable, nil])
        #expect(function.parameters.map(\.type.spelling) == ["Int", "[2 of Int]", "Bool"])
        #expect(function.parameters.map(\.spelledType) == ["&Int", "mutable &[2 of Int]", "Bool"])
    }

    @Test func `a pointer type is '*' and the pointee's type, which may be a pointer type too`() throws {
        let file = Parser.parse("func f(_ a: *Int, b: **Int, c: [2 of *Enemy]) -> *[2 of Int] { g() }").file
        guard case .function(let function)? = file.declarations.first else {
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

    @Test(arguments: [
        ("func f(self p: &Int) {}", "1:8"),
        ("func main() {\n    f(self: 1)\n}", "2:7"),
    ])
    func `'self' labels no parameter and no argument, since it names a method's receiver`(
        source: String, position: String,
    ) {
        let message = "'self' can't label a parameter or an argument, since it names a method's receiver"
        #expect(Parser.parse(source).diagnostics.map(\.description) == ["\(position): error[E0145]: \(message)"])
    }

    @Test func `an 'extern' function is its language, its name, its parameters and its result, with no body`() {
        let file = Parser.parse("extern(c) func memcpy(_ to: *UInt8, from: *UInt8, _ count: UInt) -> *UInt8").file
        guard case .externFunction(let function)? = file.declarations.first else {
            Issue.record("expected an extern function, found \(file.declarations)")
            return
        }
        #expect((function.language, function.name) == ("c", "memcpy"))
        #expect((function.languageRange.start.column, function.languageRange.end.column) == (8, 9))
        #expect(function.parameters.map(\.label) == [nil, "from", nil])
        #expect(function.parameters.map(\.spelledType) == ["*UInt8", "*UInt8", "UInt"])
        #expect(function.result?.spelling == "*UInt8")
    }

    @Test func `an 'extern' function may leave out its result`() {
        let file = Parser.parse("extern(c) func exit(_ status: CInt)\nfunc main() {}").file
        #expect(file.declarations.map(summary(of:)) == ["extern func exit", "func main"])
        guard case .externFunction(let function)? = file.declarations.first else {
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
        let declaration = try #require(Parser.parse(source).file.declarations.first)
        #expect(declaration.declaresType == declaresType)
    }
}
