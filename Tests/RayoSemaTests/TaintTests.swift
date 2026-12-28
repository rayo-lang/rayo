import Testing
import RayoCheckedModule
import RayoDiagnostics
@testable import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport

/// The names of the functions that `source` declares in the program it checks to, and the names of those it holds a
/// body for.
private func checked(_ source: String) -> (declared: [String], withBodies: [String]) {
    let input = ParsedModule([parseSource(source).file])
    let program = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host).module
    let ids = ownFunctions(of: program)
    return (ids.map { program.functions[$0].name }, ids.filter { program.bodies[$0] != nil }.map {
        program.functions[$0].name
    })
}

/// A checker of the bodies in the module whose one file is `file`, which sees no prelude function.
private func functionChecker(of file: consuming ParsedFile) -> FunctionChecker {
    let types = DeclaredTypes(of: .init([file]), for: .host)
    return FunctionChecker(of: DeclaredModule(declaring: types), reporting: types.errors)
}

/// The IDs of the functions of `program` that the checked source declares, leaving out the prelude's.
private func ownFunctions(of program: CheckedModule) -> [FunctionID] {
    program.functions.ids.filter { program.functions[$0].module == .main }
}

struct TaintTests {
    @Test func `a file with errors checks to a program that holds a body for each untainted function alone`() {
        let program = checked("""
            func main() {
                clean()
                parses()
                types()
                callsBroken()
                callsTainted()
            }
            func clean() {}
            func parses() {
                let = 1
            }
            func types() {
                let flag: Bool = 1
            }
            func callsBroken() {
                broken()
                print(1)
            }
            func callsTainted() {
                types()
                print(1)
            }
            func broken( {
            }
            """)
        #expect(program.declared == ["main()", "clean()", "parses()", "types()", "callsBroken()", "callsTainted()"])
        #expect(program.withBodies == ["main()", "clean()", "callsTainted()"])
    }

    @Test func `a use of a name declared twice taints its body, and each function declared so keeps its own`() {
        let program = checked("""
            func main() {
                let s = S(n: 1)
                usesType()
                usesFunction()
                usesStatic()
                usesMethod(&s)
                usesNone(&s)
            }
            struct A(var a: Int)
            enum A { case x }
            struct S(var n: Int) {
                static func make() -> Int { 1 }
                static func make() -> Bool { true }
                func read() -> Int { n }
                func read() -> Bool { true }
            }
            func twice() -> Int { 1 }
            func twice() -> Bool { true }
            func usesType() { _ = A(a: 1) }
            func usesFunction() { _ = twice() }
            func usesStatic() { _ = S.make() }
            func usesMethod(_ s: &S) { _ = s.read() }
            func usesNone(_ s: &S) { print(s.n) }
            """)
        let users = program.declared.filter { $0.hasPrefix("uses") }
        #expect(users == ["usesType()", "usesFunction()", "usesStatic()", "usesMethod(_: &S)", "usesNone(_: &S)"])
        #expect(program.withBodies == [
            "main()", "S.make()", "S.make()", "S.read(self: &S)", "S.read(self: &S)", "twice()", "twice()",
            "usesNone(_: &S)",
        ])
    }

    @Test func `an error that leaves a body's meaning whole taints nothing, unless what it is in fails`() {
        let program = checked("""
            func main() {
                unusedValue()
                literal()
                index()
                noMatch()
                overloaded(true)
                let flag = Flag(on: true)
                overloaded(flag)
            }
            func unused() -> Int { 1 }
            func unusedValue() {
                unused()
                print(1)
            }
            func literal() {
                let n: Int = 9223372036854775808
                print(n)
            }
            func index() {
                let a = [1, 2]
                print(copy a[2])
            }
            func noMatch() {
                overloaded(9223372036854775808)
                print(1)
            }
            struct Flag(var on: Bool)
            func overloaded(_ b: Bool) {}
            func overloaded(_ f: &Flag) {}
            """)
        #expect(program.withBodies == [
            "main()", "unused()", "unusedValue()", "literal()", "index()",
            "overloaded(_: Bool)", "overloaded(_: &Flag)",
        ])
    }

    @Test func `a function whose declaration fails to check keeps its ID, with no declaration`() {
        let file = parseSource("func a(_ n: Nope) {}\nfunc main() {\n    b()\n}\nfunc b() {}").file
        let program = Checker.check(.init([file]), seeing: .init([standInPrelude], named: .std), for: .host).module

        // The prelude's three functions come first, then `a`, which has no declaration.
        #expect(ownFunctions(of: program).map(\.index) == [4, 5])
        #expect(ownFunctions(of: program).filter { program.bodies[$0] != nil }.map(\.index) == [4, 5])
    }

    @Test func `a use of a parameter whose type failed taints the body`() {
        // Check a function that uses such a parameter beside one that is well-formed.
        let file = parseSource("func f(n: Nope) {\n    g(n)\n    g(1)\n}\nfunc g(_ x: Int) {}").file
        let functions = functionChecker(of: file).checkedFunctions()

        // Only the first is tainted.
        #expect(functions.map { $0.body != nil } == [false, true])
    }
}

struct UntaintedFailureTests {
    @Test func `a statement left out where the body isn't tainted stops the compiler`() async throws {
        let exit = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            // A body whose single expression failed returns nothing, and must be tainted.
            let file = parseSource("func f() -> Int { 1 }").file
            guard case .declaration(let declaration) = file.items.first,
                  case .function(let function) = declaration.kind,
                  let written = DeclaredFunction.Kind.function(function).writtenBody else {
                return
            }

            // Leave the return out with no error reported.
            let body = BodyChecker(
                functions: functionChecker(of: file),
                body: written,
                declaredAs: signature(returning: .int),
                reporting: BodyErrors(reportingTo: ErrorList()),
            )
            _ = body.statements(returning: nil)
        }

        // The compiler says which promise the check broke.
        let message = String(decoding: try #require(exit).standardErrorContent, as: UTF8.self)
        #expect(message.contains("a statement whose check fails is left out only of a tainted body"))
    }
}

struct BodyErrorsTests {
    @Test func `an error taints the body that reports it, and no other`() throws {
        // Report an error in one of two bodies.
        let range = try #require(parseSource("x").diagnostics.first?.range)
        let list = ErrorList()
        let broken = BodyErrors(reportingTo: list)
        let sound = BodyErrors(reportingTo: list)
        broken.report(.notDeclared(name: "x"), at: range)

        // The module's list holds the error, and only its body is tainted.
        #expect(list.list.map(\.code) == [.notDeclared(name: "x")])
        #expect(broken.isTainted)
        #expect(!sound.isTainted)
    }

    @Test func `an error that keeps the body's meaning is counted, and taints nothing`() throws {
        // Report one such error.
        let range = try #require(parseSource("x").diagnostics.first?.range)
        let list = ErrorList()
        let errors = BodyErrors(reportingTo: list)
        errors.reportKeepingMeaning(.literalDoesntFit(type: "Int"), at: range)

        // The module's list holds it, and the body stays sound.
        #expect(errors.count == 1)
        #expect(list.list.count == 1)
        #expect(!errors.isTainted)
    }

    @Test func `a body can be tainted for what was reported elsewhere`() {
        let list = ErrorList()
        let errors = BodyErrors(reportingTo: list)
        errors.taint()
        #expect(errors.isTainted)
        #expect(list.list.isEmpty)
    }
}

struct FunctionBodiesTests {
    /// The function whose body a test checks, and one whose body it checks meanwhile.
    private let outer = FunctionID(index: 0)
    private let inner = FunctionID(index: 1)

    @Test func `a call finds a body being checked only until its check ends, whatever is checked meanwhile`() {
        // Ask for the outer body from inside it and from the inner one, and once its check ends.
        let bodies = FunctionBodies()
        var found: [Bool] = []
        func findsOuterBeingChecked() -> Bool {
            if case .beingChecked = bodies.checkForCall(of: outer, nesting: 1, by: { BodyCheck() }) {
                true
            } else {
                false
            }
        }
        _ = bodies.check(of: outer, nesting: 1) {
            found.append(findsOuterBeingChecked())
            _ = bodies.checkForCall(of: inner, nesting: 1) {
                found.append(findsOuterBeingChecked())
                return BodyCheck(result: .int)
            }
            found.append(findsOuterBeingChecked())
            return BodyCheck(result: .int)
        }
        found.append(findsOuterBeingChecked())
        #expect(found == [true, true, true, false])
    }

    @Test func `a body that a call needs counts toward the nesting limit with the body around the call`() {
        // Need the inner body from inside one that takes all but one of the levels.
        let limit = NestingKind.expression.maximumDepth
        let fitting = calledBody(nesting: 1, insideBodyNesting: limit - 1)
        let tooDeep = calledBody(nesting: 2, insideBodyNesting: limit - 1)

        // Only the one that fits is checked.
        guard case .checked? = fitting, case .tooDeep? = tooDeep else {
            Issue.record("expected one body that fits, and one that nests too deep")
            return
        }
    }

    /// What a call finds of a body that nests `levels` levels deep, from inside one that nests `outerLevels` deep.
    private func calledBody(
        nesting levels: Int,
        insideBodyNesting outerLevels: Int,
    ) -> FunctionBodies.CalledBody? {
        let bodies = FunctionBodies()
        var called: FunctionBodies.CalledBody?
        _ = bodies.check(of: outer, nesting: outerLevels) {
            called = bodies.checkForCall(of: inner, nesting: levels) { BodyCheck(result: .int) }
            return BodyCheck(result: .int)
        }
        return called
    }

    @Test func `a body is checked once, and gives the same each time it is asked for`() {
        // Ask for one body twice.
        let bodies = FunctionBodies()
        var checks = 0
        let results = (0..<2).map { _ in
            bodies.check(of: outer, nesting: 1) {
                checks += 1
                return BodyCheck(result: .int)
            }.result
        }

        // The first ask checks it.
        #expect(checks == 1)
        #expect(results == [.int, .int])
    }
}

/// The signature of a module's function that takes nothing and returns `result`.
private func signature(returning result: RayoType) -> Signature {
    Signature(ownName: "f", target: .callee(.function(FunctionID(index: 0))), parameters: [], result: .type(result))
}
