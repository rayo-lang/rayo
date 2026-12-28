import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSource
import RayoSyntax
import Testing

/// Uses of a type `A`, of its values and of a function `A`. A struct, an enum and a function each allow some of them.
private let usesOfA = """
    struct Box(var a: A)
    func same(_ a: &A) -> A { copy a }
    func main() {
        let made = A(a: 1)
        print(made.a)
        let named: A = .x
        when named { .x { print(1) } .y {} }
        if A.x == A.y {}
        A.zero()
        let box = Box(a: A())
        same(&made).go(box.a)
        let count: Int = A()
        print(count)
        let value = A
        print(value)
    }
    """

/// Uses of a function `g` for each of the results that its declarations give.
private let usesOfG = """
    func main() {
        let flag: Bool = g()
        if flag { print(g() + 1) }
        let count: Int = g()
        print(count)
        print(g(1, 2))
    }
    """

/// A `main` that uses the member that `call` calls for each of the results that its declarations give.
private func main(calling call: String) -> String {
    """
    func main() {
        var s = S(n: 1)
        s.n = 2
        let flag: Bool = \(call)
        if flag { print(\(call) + 1) }
        let count: Int = \(call)
        print(count)
    }
    """
}

/// The errors of a module of `files`, in the order that the compiler is given them, each as its file's index, its line
/// and its code.
private func errors(inFiles files: String...) -> [String] {
    // Parse each file as one of its own.
    let parsed = files.enumerated().map { index, text in
        SourceFile(id: SourceFileID(index: index), bytes: Array(text.utf8)).parse()
    }

    // Check them as one module.
    let module = ParsedModule(parsed.compactMap(\.file))
    let checked = Checker.check(module, seeing: .init([standInPrelude], named: .std), for: .host)
    return (parsed.flatMap(\.diagnostics) + checked.diagnostics).inSourceOrder.map { error in
        "\(error.range?.file.index ?? -1):\(error.range?.start.line ?? 0) \(error.code.identifier)"
    }
}

@Suite("Names declared twice")
struct RepeatedDeclarationTests {
    @Test(arguments: [
        ("enum A { case x, y }", "struct A(var a: Int)", "E0207"),
        ("struct A(var a: Int)", "struct A(var b: Bool)", "E0207"),
        ("enum A { case x, y }", "enum A { case x(Int), z }", "E0207"),
        ("struct A(var a: Int)", "func A() -> Int { 1 }", "E0207"),
        ("enum A { case x, y }", "func A(_ n: Bool) -> Int { if n { 1 } else { 2 } }", "E0207"),
    ])
    func `a type whose name another declaration has gets one error, whatever its uses need`(
        first: String,
        second: String,
        code: String,
    ) {
        for (one, other) in [(first, second), (second, first)] {
            #expect(errors(inFiles: "\(one)\n\(other)\n\(usesOfA)") == ["0:2 \(code)"])
            #expect(errors(inFiles: one, usesOfA, other) == ["2:1 \(code)"])
        }
    }

    @Test(arguments: [
        ("func g() -> Int { 1 }", "func g() -> Bool { true }"),
        // Another function of the name doesn't tell the two apart.
        ("func g() -> Int { 1 }", "func g() -> Bool { true }\nfunc g(_ n: Int) -> Int { n }"),
        ("extern(c) func g() -> Int32", "func g() -> Bool { true }"),
    ])
    func `a function declared twice gets one error, whatever its calls need`(first: String, second: String) {
        for (one, other) in [(first, second), (second, first)] {
            let line = one.split(separator: "\n").count + 1
            #expect(errors(inFiles: "\(one)\n\(other)\n\(usesOfG)") == ["0:\(line) E0202"])
            #expect(errors(inFiles: one, usesOfG, other) == ["2:1 E0202"])
        }
    }

    @Test(arguments: [
        ("static func g() -> Int { 1 }", "static func g() -> Bool { true }", "S.g()", "E0202"),
        ("func g() -> Int { 1 }", "func g() -> Bool { true }", "s.g()", "E0202"),
        ("mutating func g() -> Int { n += 1; return n }", "func g() -> Bool { true }", "s.g()", "E0418"),
    ])
    func `a member declared twice gets one error, whatever its calls need`(
        first: String,
        second: String,
        call: String,
        code: String,
    ) {
        for (one, other) in [(first, second), (second, first)] {
            // The type's own body calls the member by its bare name.
            let inside = call.hasPrefix("S") ? "static func h() -> Bool { g() }" : "mutating func h() -> Bool { g() }"
            let type = "struct S(var n: Int) {\n\(one)\n\(other)\n\(inside)\n}"
            #expect(errors(inFiles: "\(type)\n\(main(calling: call))") == ["0:3 \(code)"])
            #expect(errors(inFiles: main(calling: call), type) == ["1:3 \(code)"])
        }
    }

    @Test func `a static function that a case leaves no name to gets one error, whatever their uses need`() {
        let type = "enum E {\ncase a(Int), b\nstatic func a(_ n: Int) -> Bool { n > 0 }\n}"
        let uses = """
            func main() {
                let flag: Bool = E.a(1)
                let e: E = .a(2)
                when e { .a(n) { print(n) } .b { print(flag) } }
            }
            """
        #expect(errors(inFiles: "\(type)\n\(uses)") == ["0:3 E0202"])
    }

    @Test func `the bodies of the first type of a name are still checked, and may name it`() {
        let first = """
            enum A {
                case x, y
                func isX() -> Bool { when &self { A.x { true } .y { false } } }
                func other() -> A { if self == A.x { A.y } else { .x } }
                func copied() -> Self { Self.x }
                func broken() { nope() }
            }
            """
        #expect(errors(inFiles: "\(first)\nstruct A(var a: Int)\nfunc main() {}") == ["0:6 E0206", "0:8 E0207"])
    }

    @Test func `an overload of a function's name, or a name of another type's member, is no repeat`() {
        let source = """
            func g() -> Int { 1 }
            func g(_ n: Int) -> Bool { n > 0 }
            struct S(var n: Int) { static func g() -> Int { 1 } }
            struct T(var n: Int) { static func g() -> Bool { true } }
            func main() {
                let a: Bool = g(g())
                let b: Bool = S.g()
                print(a)
                print(b)
                print(T.g())
            }
            """
        #expect(errors(inFiles: source) == ["0:7 E0213"])
    }
}
