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
