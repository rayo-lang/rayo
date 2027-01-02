import RayoDiagnostics
import RayoSemaTestSupport
import RayoSyntax
import Testing

struct `The uses of what a refused declaration declares` {
    @Test(arguments: [
        // A modifier that isn't built yet, before each kind of declaration.
        ("public func f() -> Int { 1 }", "_ = f()", "public"),
        ("private struct T(let a: Int)", "_ = T(a: 1).a", "private"),
        ("public enum E { case a }", "_ = E.a", "public"),
        ("public extension Int { func twice() -> Int { self * 2 } }", "let x = 3\n_ = x.twice()", "public"),
        ("private extension Int { init(b: Bool) { self = 1 } }", "_ = Int(b: true)", "private"),
        // A word that is no modifier at all.
        ("internal func f() -> Int { 1 }", "_ = f()", "internal"),
    ])
    func `after a word that begins no declaration report nothing more`(
        declaration: String,
        use: String,
        word: String,
    ) {
        #expect(errors("func main() {\n\(use)\n}\n\(declaration)") == [
            .missingDeclaration(keywords: .inFile, found: .token(word)),
        ])
    }

    @Test(arguments: [
        ("public init(m: Int) { self.init(n: m) }",
         ErrorCode.missingDeclaration(keywords: .inType, found: .token("public"))),
        ("extern init(m: Int) { self.init(n: m) }", .missingExternLanguage(found: .token("init"))),
    ])
    func `in a type's body report nothing more`(member: String, error: ErrorCode) {
        #expect(errors("struct S(let n: Int) {\n\(member)\n}\nfunc main() { _ = S(m: 1).n }") == [error])
    }

    @Test(arguments: [
        ("static", ErrorCode.missingStaticIf(found: .token("extension"))),
        ("mutating", .missingFuncAfterModifier(modifier: "mutating", found: .token("extension"))),
        ("extern(c)", .missingExternFunc(found: .token("extension"))),
        ("extern", .missingExternLanguage(found: .token("extension"))),
    ])
    func `after a modifier that only a function takes report nothing more`(modifier: String, error: ErrorCode) {
        let main = "func main() { let x = 3; _ = x.twice() }"
        #expect(errors("\(modifier) extension Int { func twice() -> Int { self * 2 } }\n\(main)") == [error])
    }

    @Test(arguments: ["case b", "case b, c(Int)", "case c(Int), b", "public case b"])
    func `after a case in an extension report nothing more`(line: String) {
        let source = "enum E { case a }\nextension E {\n\(line)\n}\nfunc main() { _ = E.b; let e: E = .b; _ = e }"
        #expect(errors(source) == [.extensionCase])
    }

    @Test(arguments: [
        ("var b: Int", "var"), ("let b = 1", "let"), ("var b: Int { 3 }", "var"), ("let c: Int, b: Int", "let"),
        ("public var b: Int", "var"), ("mutating var b: Int { 3 }", "var"), ("extern var b: Int", "var"),
    ])
    func `after a field in an extension or a type's body report nothing more`(line: String, keyword: String) {
        // Read the field through a value, and by its bare name in a method.
        let found = FoundToken.token(keyword)
        let use = "func main() { _ = S(n: 1).b }"
        #expect(errors("struct S(let n: Int)\nextension S {\n\(line)\nfunc f() -> Int { b }\n}\n\(use)") == [
            .missingDeclaration(keywords: .inExtension, found: found),
        ])
        #expect(errors("struct S(let n: Int) {\n\(line)\nfunc f() -> Int { b }\n}\n\(use)") == [
            .missingDeclaration(keywords: .inType, found: found),
        ])
    }

    @Test func `that is a field in a struct's body include the calls that would give it a value`() {
        #expect(errors("struct S {\n    var x: Int\n}\nfunc main() { _ = S(x: 1).x }") == [
            .missingDeclaration(keywords: .inType, found: .token("var")),
        ])
    }

    @Test(arguments: ["static let b = 1", "private static let b = 1"])
    func `that is a static field report nothing more`(line: String) {
        #expect(errors("struct S(let n: Int) {\n\(line)\n}\nfunc main() { _ = S.b }") == [
            .missingDeclaration(keywords: .inType, found: .token("let")),
        ])
    }

    @Test(arguments: [
        ("public case b(Int), c", ErrorCode.missingDeclaration(keywords: .inType, found: .token("public"))),
        ("static case b(Int), c", .missingFuncAfterModifier(modifier: "static", found: .token("case"))),
        ("extern case b(Int), c", .missingExternLanguage(found: .token("case"))),
    ])
    func `after a word before an enum's case report nothing more, and stay whole`(line: String, error: ErrorCode) {
        let source = """
            enum E {
                case a
                \(line)
            }
            func main() {
                let e = E.b(1)
                when &e { .a { } .b(_) { } .c { } }
                let f: Bool = E.c
            }
            """
        #expect(errors(source) == [error, .typeMismatch(expected: "Bool", found: "E")])
    }

    @Test(arguments: [
        "let limit = 10", "public let limit = 10", "static let limit = 10", "let (limit, other) = pair()",
    ])
    func `that is a variable of the file report nothing more`(line: String) {
        #expect(errors("\(line)\nfunc main() { print(limit) }") == [
            .missingDeclaration(keywords: .inFile, found: .token("let")),
        ])
    }

    @Test(arguments: [
        "var cache: Map<Int, Foo>\nstruct Foo(let a: Int)", "struct Foo(let a: Int)\nlet m: Map<String, Foo> = 1",
        "let (a, b): Map<Int, Foo> = f()\nstruct Foo(let a: Int)",
        "struct Foo(let a: Int)\nlet (a, b) = Map<Int, Foo>()",
    ])
    func `that has type arguments leave the types of the arguments as they are`(source: String) {
        let reported = errors("\(source)\nfunc main() { let b: Bool = Foo(a: 1) }")
        #expect(reported.count == 2)
        #expect(reported.last == .typeMismatch(expected: "Bool", found: "Foo"))
    }

    @Test func `that is a case in a struct's body leave the errors of the struct's initializer's calls`() {
        #expect(errors("struct S(let n: Int) {\ncase b\n}\nfunc main() { _ = S(n: true); _ = S.b }") == [
            .missingDeclaration(keywords: .inType, found: .token("case")),
            .fieldTypeMismatch(field: "n", expected: "Int", found: "Bool"),
        ])
    }

    @Test func `that is a field in an enum's body leave the errors of its initializers' calls`() {
        let source = "enum E {\ncase a\nvar x: Int\ninit(b: Bool) { self = .a }\n}\nfunc main() { _ = E(b: 3) }"
        #expect(errors(source).count == 2)
    }

    @Test func `named '_' stay unknown, and its name is no second error`() {
        #expect(errors("let _ = 10\nstruct S(let n: Int) {\n    var _: Int\n}\nfunc main() {}") == [
            .missingDeclaration(keywords: .inFile, found: .token("let")),
            .missingDeclaration(keywords: .inType, found: .token("var")),
        ])
    }

    @Test func `hide no error in the body of a declaration that the parser goes on to`() {
        #expect(errors("public func f() -> Int { true }\nfunc main() {}").count == 2)
    }
}
