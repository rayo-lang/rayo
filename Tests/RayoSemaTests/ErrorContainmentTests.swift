import Testing
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport

/// The codes of the errors and warnings that checking `source` reports, and whether the checked program holds a body
/// for its `main`, which the stages after checking would go on to check, or nil where it declares no `main`.
private func checked(_ source: String) -> (errors: [ErrorCode], mainHasBody: Bool?) {
    let (file, syntaxErrors) = parseSource(source)
    let (program, checkErrors) = Checker.check(.init([file]), seeing: .init([standInPrelude], named: .std), for: .host)
    let main = program.functions.ids.first { program.functions[$0].name == "main()" }
    return ((syntaxErrors + checkErrors).inSourceOrder.map(\.code), main.map { program.bodies[$0] != nil })
}

struct ErrorContainmentTests {
    @Test func `only executable checking requires a main in the source file`() {
        // Check one source as each product, where only the prelude has a `main`.
        let input = ParsedModule([parseSource("func helper() {}").file])
        let std = ParsedModule([parseSource("func main() {}").file], named: .std)
        let library = Checker.check(input, seeing: std, for: .host, as: .library)
        let executable = Checker.check(input, seeing: std, for: .host, as: .executable)

        // The prelude's `main` isn't the program's.
        #expect(library.diagnostics.isEmpty)
        #expect(executable.diagnostics.map(\.code) == [.noMain])
        #expect(executable.module.product == .library)
    }

    @Test(arguments: [
        // A function that failed to parse, with its name.
        ("func broken( {\n}", [ErrorCode.missingParameterName(found: .token("{"))]),
        // A function whose parameter's type names no type.
        ("func broken(_ n: Nope) {}", [.notAType(name: "Nope")]),
        // A function whose parameter's type, or whose result type, is a struct that can't be laid out.
        ("struct Loop(let next: Loop)\nfunc broken(_ n: &Loop) {}", [.containsItself(name: "Loop")]),
        ("struct Loop(let next: Loop)\nfunc broken(_ n: Int) -> Loop { broken(n) }", [.containsItself(name: "Loop")]),
        // A function whose body gives its result type, and fails.
        ("func broken(_ n: Int) { true + 1 }", [
            .numberOperands(op: "+", left: .named("Bool"), right: .named("Int")),
        ]),
    ])
    func `a call to a function whose declaration failed reports nothing more, and taints its caller`(
        declaration: String, expected: [ErrorCode],
    ) {
        let reported = checked("func main() {\n    broken(1)\n}\n" + declaration)
        #expect(reported.errors == expected)
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: [
        // A member whose result type names no type, called for its value and for nothing.
        ("s.f()", "func f() -> Nope { 1 }"),
        ("_ = s.f()", "func f() -> Nope { 1 }"),
        ("s.f()", "mutating func f() -> Nope { 1 }"),
        ("_ = s.f()", "mutating func f() -> Nope { 1 }"),
        ("s.f()", "consuming func f() -> Nope { 1 }"),
        ("_ = s.f()", "consuming func f() -> Nope { 1 }"),
        ("S.f()", "static func f() -> Nope { 1 }"),
        ("_ = S.f()", "static func f() -> Nope { 1 }"),
        // A member whose parameter's type names no type, alone and beside another of its name.
        ("s.f(1)", "func f(_ n: Nope) {}"),
        ("S.f(1)", "static func f(_ n: Nope) {}"),
        ("s.f(1)", "func f(_ n: Nope) {}\n    func f() {}"),
        ("S.f(1)", "static func f(_ n: Nope) {}\n    static func f() {}"),
    ])
    func `a call to a member whose declaration failed reports nothing more, and taints its caller`(
        call: String,
        member: String,
    ) {
        // Call the member on a place that can change, as a 'mutating' method needs.
        let source = "func main() {\n    var s = S(a: 1)\n    \(call)\n}\nstruct S(var a: Int) {\n    \(member)\n}"
        let reported = diagnostics(source)

        // The one error is at the type's name.
        #expect(reported.map(\.code) == [.notAType(name: "Nope")])
        #expect(coveredText(reported, in: source) == ["Nope"])
        #expect(checked(source).mainHasBody == false)
    }

    @Test(arguments: [
        ("{ .x }", []),
        ("{ return .x }", []),
        ("{ [.x] }", []),
        ("{ [] }", []),
        ("{ if 1 < 2 { .x } else { [] } }", []),
        ("{ .x(nope()) }", [ErrorCode.notDeclared(name: "nope")]),
        ("{ return }", []),
        ("{ return 1 }", []),
        // A mistake whatever the type is.
        ("{ let n = 1; return &n }", [.unsupportedReference]),
    ])
    func `a returned value reports only its own errors where the written result type failed`(
        body: String,
        expected: [ErrorCode],
    ) {
        #expect(errors("func main() {}\nfunc f() -> Nope \(body)") == [.notAType(name: "Nope")] + expected)
    }

    @Test(arguments: [
        // A member of a kind that a type's body can't hold yet.
        ("s.f()", "extern(c) func f()", ErrorCode.unsupportedMember),
        ("S.f()", "extern(c) func f()", .unsupportedMember),
        ("_ = S.T(a: 1)", "struct T(var a: Int)", .unsupportedMember),
        ("_ = S.T.a", "enum T { case a }", .unsupportedMember),
        // One of such a kind that failed to parse too.
        ("s.f(1)", "extern(c) func f(a: )", .missingType(found: .token(")"))),
        ("_ = S.T(a: 1)", "struct T(var a: )", .missingType(found: .token(")"))),
    ])
    func `a use of a member that a type's body can't hold reports nothing more, and taints the body`(
        use: String,
        member: String,
        expected: ErrorCode,
    ) {
        // Declare the member in a struct and in an enum.
        let body = "func f(_ s: &S) {}\nfunc main() {\n    let s = make()\n    \(use)\n}\n"
        let inStruct = checked(body + "func make() -> S { S() }\nstruct S {\n    \(member)\n}")
        let inEnum = checked(body + "func make() -> S { .only }\nenum S {\n    case only\n    \(member)\n}")

        // Only the member itself is reported.
        #expect(inStruct.errors == [expected])
        #expect(inStruct.mainHasBody == false)
        #expect(inEnum.errors == [expected])
        #expect(inEnum.mainHasBody == false)
    }

    @Test(arguments: [
        // A signature, a body, and the parts of a type.
        "struct S {\n    TYPE\n    func g(_ t: T) {}\n}",
        "struct S {\n    TYPE\n    static func g(_ t: T) -> T { t }\n}",
        "struct S {\n    TYPE\n    func g() { let t: T = 1 }\n}",
        "struct S {\n    TYPE\n    func g(_ a: *T, _ b: [2 of T]) {}\n}",
        "struct S(var a: T) {\n    TYPE\n}",
        "enum S {\n    case a(T)\n    TYPE\n}",
        // The name may mean the type inside rather than the module's.
        "struct T(var c: Int)\nstruct S {\n    TYPE\n    func g() { let t: T = 1 }\n}",
        // An extension's body, of a struct and of a number type, whose other bodies see the name too.
        "struct S {}\nextension S {\n    TYPE\n    func g(_ t: T) {}\n}",
        "struct S { func g(_ t: T) {} }\nextension S {\n    TYPE\n}",
        "extension Int {\n    TYPE\n    func g(_ t: T) {}\n}\nextension Int { func h() { let t: T = 1 } }",
        "struct T(var c: Int)\nextension Int {\n    TYPE\n    func g() { let t: T = 1 }\n}",
    ])
    func `a type refused in another's body is reported once, wherever that body names it`(declarations: String) {
        // Refuse a type for its place, and one that failed to parse too.
        for (type, expected) in [
            ("struct T(var b: Int)", ErrorCode.unsupportedMember),
            ("enum T { case b }", .unsupportedMember),
            ("struct T(var b: )", .missingType(found: .token(")"))),
        ] {
            let source = declarations.replacing("TYPE", with: type)
            #expect(errors(source + "\nfunc main() {}") == [expected], "\(source)")
        }
    }

    @Test func `a type refused in another's body has no name outside it`() {
        #expect(errors("struct S { struct T(var b: Int) }\nfunc f(_ t: T) {}\nfunc main() {}") == [
            .unsupportedMember, .notAType(name: "T"),
        ])
    }

    @Test(arguments: ["extern(c) func _()", "extern(pascal) func _()", "func _() {}"])
    func `a function named '_' declares no name, whatever its kind`(declaration: String) {
        let reported = errors("\(declaration)\nfunc main() { unsafe _() }")
        #expect(reported.contains(.underscoreDeclared))
        #expect(reported.last == .notDeclared(name: "_"))
    }

    @Test(arguments: [
        ("enum E { case _, _ }", [ErrorCode.underscoreDeclared, .underscoreDeclared]),
        ("struct S(var _: Int, let _: Int)", [.underscoreDeclared, .underscoreDeclared]),
        // A name that repeats beside them is still reported.
        ("enum E { case a, _, a, _ }", [.underscoreDeclared, .alreadyDeclared(name: "a"), .underscoreDeclared]),
    ])
    func `each case or field named '_' is reported once`(declaration: String, expected: [ErrorCode]) {
        #expect(errors("\(declaration)\nfunc main() {}") == expected)
    }

    @Test(arguments: ["extern(c) func _()", "struct _(var a: Int)"])
    func `a member named '_' that a type's body can't hold declares no name`(member: String) {
        #expect(errors("struct S { \(member) }\nfunc main() { S._() }") == [
            .unsupportedMember, .noSuchMember(type: "S", name: "_"),
        ])
        #expect(errors("struct S {\n    \(member)\n    func g(_ a: _) {}\n}\nfunc main() {}") == [
            .unsupportedMember, .notAType(name: "_"),
        ])
    }

    @Test(arguments: [
        // A second type of a name, and one that contains itself.
        ("struct S(var a: Int)\nstruct S(var b: Int) { extern(c) func f() }", ErrorCode.alreadyDeclared(name: "S")),
        ("struct S(var a: S) { extern(c) func f() }", .containsItself(name: "S")),
    ])
    func `a member that a type's body can't hold is reported in a type that failed`(
        source: String,
        expected: ErrorCode,
    ) {
        #expect(errors(source + "\nfunc main() {}") == [expected, .unsupportedMember])
    }

    @Test(arguments: ["unsafe broken(1)", "unsafe broken()", "unsafe broken(true)", "_ = unsafe broken(1) + 1"])
    func `a call of a C function declared twice reports nothing more, and taints its caller`(call: String) {
        let declarations = "extern(c) func broken()\nextern(c) func broken(_ n: Int) -> Int"
        let reported = checked("func main() {\n    \(call)\n}\n" + declarations)
        #expect(reported.errors == [.cSymbolDeclaredTwice(name: "broken")])
        #expect(reported.mainHasBody == false)
    }

    @Test func `a call to a method whose result is too large for the stack fails, and taints its caller`() {
        let source = """
            func main() { _ = S(a: 1).f() }
            struct S(var a: Int) {
                func f() -> [9223372036854775807 of UInt8] { self.f() }
            }
            """
        let reported = checked(source)
        #expect(reported.errors == [.tooLargeForStack(type: "[9223372036854775807 of UInt8]")])
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: [
        // A struct that failed to parse, with its name.
        ("struct Broken(var x Int)", [ErrorCode.unclosedFields(found: .token("Int"))]),
        // A struct whose field's type names no type.
        ("struct Broken(var x: Nope)", [.notAType(name: "Nope")]),
        // A struct that contains itself, and one that contains it.
        ("struct Broken(var inner: Loop)\nstruct Loop(var next: Loop)", [.containsItself(name: "Loop")]),
        // A struct that contains, through a sound one, a struct whose field's type names no type.
        ("struct Broken(var a: A)\nstruct A(var b: B)\nstruct B(var x: Nope)", [.notAType(name: "Nope")]),
    ])
    func `a use of a struct whose declaration failed reports nothing more, and taints the body`(
        declaration: String, expected: [ErrorCode],
    ) {
        let reported = checked("func main() {\n    let b: Broken = Broken(x: 1)\n    print(b)\n}\n" + declaration)
        #expect(reported.errors == expected)
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: ["let b: Broken", "var c = 1\n    unsafe { _ = ptr(to: mutable c).cast(to: Broken.self) }"])
    func `a type that only names a struct whose declaration failed taints the body`(use: String) {
        let reported = checked("func main() {\n    \(use)\n}\nstruct Broken(var x: Nope)")
        #expect(reported.errors == [.notAType(name: "Nope")])
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: [
        // A cast takes a type, which is checked as one.
        ("nope().cast(to: Int.self)", [ErrorCode.notDeclared(name: "nope")]),
        ("unsafe nope().cast(to: Int.self).advanced(by: 1).cast(to: UInt8.self)", [.notDeclared(name: "nope")]),
        ("nope().cast(to: Missing.self)", [.notDeclared(name: "nope"), .notAType(name: "Missing")]),
        // The method might also be a struct's, which takes values.
        ("nope().cast(to: 1)", [.notDeclared(name: "nope")]),
        ("nope().cast(to: missing)", [.notDeclared(name: "nope"), .notDeclared(name: "missing")]),
    ])
    func `a cast of a value that failed checks the type it names as a type`(call: String, expected: [ErrorCode]) {
        #expect(errors("func main() { _ = \(call) }") == expected)
    }

    @Test func `a body with an error in it alone has no body to give the later stages`() {
        let reported = checked("func main() {\n    for e in unsafe {\n        var t = [1]\n        &t\n    } {}\n}")
        #expect(reported.errors == [.lentPastBlock(place: "t")])
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: [
        "static if true {\n    DECLARATIONS\n} else if false {}",
        "static if true {} else if false {\n    DECLARATIONS\n}",
        "static if true {} else if false {} else {\n    DECLARATIONS\n}",
        "static if true {} else static false {\n    DECLARATIONS\n}",
        "static if true {} else static {\n    DECLARATIONS\n}",
        "static if target.platform = .macOS {\n    DECLARATIONS\n}",
    ])
    func `a use of a declaration in a 'static if' that failed to parse reports nothing more`(staticIf: String) {
        let uses = """
            func f(_ s: &S) { g(); take(E.a) }
            func main() { let s = S(); f(&s) }

            """
        let declarations = "func g() {}\n struct S\n enum E { case a }\n func take(_ e: E) {}"
        let source = staticIf.replacing("DECLARATIONS", with: declarations)
        #expect(errors(uses + source) == errors(source))
        #expect(!errors(source).isEmpty)
    }

    @Test(arguments: [
        // A struct whose header lacks its `(`, or has a `)` too many.
        ("struct T let a: Int, let b: Int)", ErrorCode.unendedDeclaration(found: .token("let"))),
        ("struct T(let a: Int, let b: Int)) {\n    func sum() -> Int { a + b }\n}",
         .unendedDeclaration(found: .token(")"))),
        // Any other text after it.
        ("struct T(let a: Int, let b: Int) { func sum() -> Int { a + b } } 1", .unendedDeclaration(found: .token("1"))),
    ])
    func `a use of a struct that runs on past its end reports nothing more`(
        declaration: String,
        expected: ErrorCode,
    ) {
        let uses = """
            struct Holder(var t: T, let all: [2 of T])
            func sum(_ t: &T) -> Int { t.a + t.b }
            func make() -> T { T(a: 1, b: 2) }
            func main() {
                var t = make()
                t.a = 3
                print(sum(&t) + t.a + t.sum())
                for each in [t, T(a: 1, b: 2)] { print(each.b) }
                let holder = Holder(t: t, all: .init(repeating: make()))
                print(holder.all[0].a)
                unsafe { _ = ptr(to: t.a).cast(to: UInt8.self) }
            }

            """
        let reported = checked(uses + declaration)
        #expect(reported.errors == [expected])
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: [
        ("extern(c) func broken(size: UInt)) -> *Int", ErrorCode.unendedDeclaration(found: .token(")"))),
        ("extern c) func broken(size: UInt) -> *Int", .missingExternLanguage(found: .token("c"))),
        ("extern(c func broken(size: UInt) -> *Int", .missingExternLanguage(found: .token("func"))),
    ])
    func `a use of an 'extern' function that failed to parse reports nothing more`(
        declaration: String,
        expected: ErrorCode,
    ) {
        let uses = """
            func make() -> *Int { unsafe broken(size: 8) }
            func main() {
                let p = unsafe broken(size: 8)
                unsafe { p.pointee = 3 }
                print(unsafe p.pointee)
                _ = unsafe broken(size: 1).cast(to: UInt8.self)
            }

            """
        let reported = checked(uses + declaration)
        #expect(reported.errors == [expected])
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: ["case a x: Int)", "case a x: Int, y: Int)", "case a(x: Int))"])
    func `a use of a case that runs on past its end reports nothing more`(line: String) {
        let source = """
            enum E {
                \(line)
                case b
            }
            func value(of e: &E) -> Int { when e { .a(x) { x } .b { 2 } } }
            func main() {
                let e: E = .a(x: 1)
                print(value(of: &e))
                _ = E.a(x: 2)
            }
            """
        let reported = checked(source)
        #expect(reported.errors.count == 1)
        #expect(reported.mainHasBody == false)
    }

    @Test(arguments: ["enum Broken: { case a }", "enum Broken\n"])
    func `a use of an enum that failed to parse reports nothing more`(declaration: String) {
        let uses = """
            func take(_ b: &Broken) { when &b { .a {} } }
            func main() { let b: Broken = .a; take(&b); _ = Broken.a }

            """
        #expect(errors(uses + declaration) == errors(declaration))
        #expect(errors(declaration).count == 1)
    }

    @Test(arguments: [
        // The type, and a value of it, give a member that failed.
        "_ = State.go(1)",
        "_ = State.go",
        "_ = s.hit(1)",
        // A case that failed might make a value wherever one of its enum stands.
        "_ = State.running(speed: 1)",
        "_ = State.running",
        "let t: State = .running(speed: 1)\n_ = t",
        "let t: State = .running\n_ = t",
        "take(.running(speed: 1))",
        "take(.running)",
        "_ = s == .running",
        // A pattern that names the case binds names that nothing says the type of.
        "when &s { .running(_) {} else {} }",
        "when &s { .running(v) where v > 1 { _ = v } .idle {} }",
        "when &s { State.running(speed: v) { _ = v } else {} }",
        "when &w { .on(.running(v)) { _ = v } .off {} }",
        // The other cases are all that a match is known to need.
        "when &s { .idle {} }",
        // Nothing says that a value of the enum isn't copyable, or that it is.
        "when s { .idle {} }",
        "let t = copy s\n_ = t",
        "let t = consume s\n_ = t",
        // A failed function might be what a call means, where a case has its name.
        "_ = State.idle(a: 1)",
        "let t: State = .idle(a: 1)\n_ = t",
    ])
    func `a use of a member of an enum that failed to parse reports nothing more`(use: String) {
        let declarations = """
            enum State {
                case idle
                case running(speed: )
                static func go(a: ) -> Int { 1 }
                static func idle(a: ) -> State { .idle }
                func hit(a: ) -> Int { 1 }
            }
            enum Wrapper { case on(State), off }
            func take(_ s: State) { _ = consume s }

            """
        let reported = errors(declarations + "func f(_ s: State, _ w: Wrapper) {\n\(use)\n}")
        #expect(reported == errors(declarations))
        #expect(reported.count == 4)
    }

    @Test(arguments: [
        "take(.running(count: 1))",
        "take(.halted)",
        "take(if n == 1 { .halted } else { .halted })",
        "take(unsafe { .halted })",
        "takeAll([.halted])",
        "takeAll(.init(repeating: .halted))",
        "takeWrapped(.on(.halted))",
        // Each function owns the argument that the call lends.
        "takeBeside(.halted, &n)",
    ])
    func `a call that may pass a case that failed to parse to one of several functions reports nothing more`(
        call: String,
    ) {
        let declarations = """
            enum State { case idle, running(speed: ), halted(speed: ) }
            enum Other { case running(count: Int), halted }
            enum StateWrapper { case on(State), off }
            enum OtherWrapper { case on(Other), off }
            func take(_ s: State) { _ = consume s }
            func take(_ o: Other) { _ = consume o }
            func takeAll(_ s: [1 of State]) { _ = consume s }
            func takeAll(_ o: [1 of Other]) { _ = consume o }
            func takeWrapped(_ s: StateWrapper) { _ = consume s }
            func takeWrapped(_ o: OtherWrapper) { _ = consume o }
            func takeBeside(_ s: State, _ n: Int) { _ = consume s }
            func takeBeside(_ o: Other, _ n: Int) { _ = consume o }

            """
        let reported = errors(declarations + "func f(_ n: Int) { \(call) }")
        #expect(reported == errors(declarations))
        #expect(reported.count == 2)
    }

    @Test func `an 'if' in a call that fails for another reason isn't asked for the type the call would give it`() {
        let source = """
            enum State { case idle, load(Int) }
            func take(_ s: State, _ n: Int) { _ = consume s }
            func take(_ s: State, _ b: Bool) { _ = consume s }
            func f(_ n: Int) { take(if n == 1 { .idle } else { .load(9223372036854775808) }, nope) }
            """
        #expect(errors(source) == [.literalDoesntFit(type: "Int"), .notDeclared(name: "nope")])
    }

    // The target could have had a type that each value fits, so nothing says that a value is wrong.
    @Test(arguments: [
        "nope = .off",
        "nope.mode = .on(1)",
        "nope += .off",
        "nope = []",
        "nope += []",
        "nope = [.off, 1]",
        "nope = [[1, 2], .init(repeating: byte)]",
        "nope = [byte, 300]",
        "nope = [byte, short]",
    ])
    func `a value that waits for the type of a target that failed reports nothing more`(assignment: borrowing String) {
        let source = "func f(_ byte: UInt8, _ short: UInt16) { \(copy assignment) }"
        #expect(errors(source) == [.notDeclared(name: "nope")])
    }

    @Test(arguments: ["hit", "if flag { hit } else { copy hit }", "unsafe { hit }"])
    func `a place given bare beside a target that failed is still reported`(value: borrowing String) {
        let source = "struct Hit(var damage: Int)\nfunc f(_ hit: &Hit, _ flag: Bool) { nope = \(copy value) }"
        let marks = PlaceMarks("hit", mayMove: false, mayLend: false)
        #expect(errors(source) == [.notDeclared(name: "nope"), .assignmentBorrowsPlace(marks: marks)])
    }

    @Test(arguments: [
        "enum State { case idle = 0, running = 1 }",
        "enum State { case idle(x: Int)), running }",
        "enum State { case idle(x: Int) -> Int, running }",
    ])
    func `a case written before text that belongs to no case leaves the cases after it in use`(declaration: String) {
        let uses = """
            func f(_ s: &State) { when &s { .idle {} .running {} } }
            func main() { let s: State = .running; f(&s); _ = State.running }

            """
        #expect(errors(uses + declaration) == errors(declaration))
        #expect(!errors(declaration).isEmpty)
    }

    @Test func `a use of a case that failed to parse hides no error in its arguments`() {
        let source = """
            enum State { case idle, running(speed: ) }
            func f() {
                _ = State.running(nope1)
                let s: State = .running(speed: 9223372036854775808)
                _ = s
            }
            """
        #expect(errors(source) == [
            .missingType(found: .token(")")), .notDeclared(name: "nope1"), .literalDoesntFit(type: "Int"),
        ])
    }

    @Test(arguments: ["case only(x: )", "case"])
    func `an enum whose every case failed to parse isn't reported as empty`(line: String) {
        #expect(errors("enum E {\n    \(line)\n}").count == 1)
    }

    @Test(arguments: [
        // The arm that failed may take the case the others leave, and give the value or return as they do.
        (".b { 2 }", []),
        (".b { return 2 }", []),
        ("", []),
        // The other arms are still checked.
        (".b { nope }", [ErrorCode.notDeclared(name: "nope")]),
        (".c { 2 }", [.invalidPattern(type: "E")]),
    ])
    func `an arm that failed to parse reports only its syntax error`(arm: String, expected: [ErrorCode]) {
        let source = """
            enum E {
                case a
                case b
            }
            func f(_ e: &E) -> Int {
                when e {
                    .a = { 1 }
                    \(arm)
                }
            }
            func g() -> Int { true }
            """
        #expect(errors(source) == [.missingBlock(found: .token("="))] + expected + [
            .typeMismatch(expected: "Int", found: "Bool"),
        ])
    }

    @Test(arguments: [
        ("extern(c) func puts(_ s: *Int -> Int32", ErrorCode.unclosedParameters(found: .token("->"))),
        ("struct G(var a: Int", .unclosedFields(found: .newline)),
        ("func g(_ a: Int { print(a) }", .unclosedParameters(found: .token("{"))),
    ])
    func `a list that is never closed is one error, and the functions after it are checked`(
        declaration: String,
        expected: ErrorCode,
    ) {
        #expect(errors("\(declaration)\nfunc main() { print(1) }\nfunc h() { nope() }") == [
            expected, .notDeclared(name: "nope"),
        ])
    }

    @Test func `no missing 'return' is reported after a statement that failed to parse`() {
        #expect(errors("func main() {}\nfunc f() -> Int {\n    return )\n}") == [
            .missingExpression(found: .token(")")),
        ])
    }

    @Test(arguments: [
        // The second declaration of the name is reported at its name, whichever failed to parse.
        ("struct P(let x Int)\nstruct P(let x: Int)", [ErrorCode.alreadyDeclared(name: "P")], "P"),
        ("struct P(let x: Int)\nstruct P(let x Int)", [.alreadyDeclared(name: "P")], "P"),
        ("struct f(let x Int)\nfunc f() {}", [.alreadyDeclared(name: "f")], "f"),
        ("struct _(let x Int)", [.underscoreDeclared], "_"),
    ])
    func `a struct that failed to parse takes its name, as one that parsed does`(
        source: String, nameErrors: [ErrorCode], covered: String,
    ) {
        let reported = diagnostics("func main() {}\n" + source)
        let nameDiagnostics = reported.filter { $0.code != .unclosedFields(found: .token("Int")) }
        #expect(reported.count == nameDiagnostics.count + 1)
        #expect(nameDiagnostics.map(\.code) == nameErrors)
        #expect(coveredText(nameDiagnostics, in: "func main() {}\n" + source) == [covered])
    }

    @Test(arguments: [
        ("func (", false),
        ("func main( {\n}", false),
        ("static if true {\n    func main() {}\n}", false),
        ("static if true {} else {\n    func () {}\n}", false),
        ("func helper( {\n}", true),
        ("extern(c) func main()", true),
        ("extern(c) func main(", true),
        ("extern c func main()", true),
        ("struct main(", true),
        ("func main() {\n    let = 1\n}", false),
        ("static if true {\n    func helper() {}\n    struct main\n}", true),
        ("static if target.platform == .macOS {\nfunc main() {}\n} else static {}", false),
        ("static if true {} else if false {\n    func main() {}\n}", false),
        ("static if 1 {\n    static if true {} else if false {\n        func main() {}\n    }\n}", false),
        ("static struct main", true),
    ])
    func `an executable reports missing main only when earlier errors cannot explain its absence`(
        source: String, reportsMissingMain: Bool,
    ) {
        let input = ParsedModule([parseSource(source).file])
        let checked = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host, as: .executable)
        #expect(checked.diagnostics.contains { $0.code == .noMain } == reportsMissingMain)
    }

    @Test func `a missing main is reported unless the target takes the branch where the parser may have skipped it`() {
        let skipped = "static if target.platform == .linux func main() {}"
        let input = ParsedModule([parseSource("static if target.platform == .macOS {\n\(skipped)\n}").file])
        let std = ParsedModule([standInPrelude], named: .std)

        for (platform, expected) in [(Target.Platform.macOS, []), (.windows, [ErrorCode.noMain])] {
            let target = Target(platform: platform, architecture: .arm64)
            let checked = Checker.check(input, seeing: std, for: target, as: .executable)
            #expect(checked.diagnostics.map(\.code) == expected, "on \(platform)")
        }
    }
}
