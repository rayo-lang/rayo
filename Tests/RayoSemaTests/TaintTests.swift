import Testing
import RayoCheckedModule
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
    return FunctionChecker(of: DeclaredModule(declaring: types), beside: .none, reporting: types.errors)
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
        #expect(ownFunctions(of: program).map(\.index) == [1, 2])
        #expect(ownFunctions(of: program).filter { program.bodies[$0] != nil }.map(\.index) == [1, 2])
    }

    @Test func `a use of a parameter whose type failed taints the body`() {
        // Check a function that uses such a parameter beside one that is well-formed.
        let file = parseSource("func f(n: Nope) {\n    g(n)\n    g(1)\n}\nfunc g(_ x: Int) {}").file
        let checker = functionChecker(of: file)
        _ = checker.checkedFunctions()

        // Only the first is tainted.
        #expect([0, 1].map { checker.errors.bodies.isTainted(FunctionID(index: $0)) } == [true, false])
    }
}

/// The checker's promise that a body missing a statement is tainted. Every check that fails taints the body it is
/// checked in, so these tests check statements outside any function's body, where an error taints none.
struct UntaintedFailureTests {
    @Test func `a statement left out where no body is tainted stops the compiler`() async throws {
        let exit = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            // A `break` outside a loop fails, and is left out.
            let file = parseSource("func main() {\n    break\n}").file
            guard case .declaration(let declaration) = file.items.first,
                  case .function(let main) = declaration.kind,
                  case .body(let block) = main.implementation else {
                return
            }

            let body = BodyChecker(
                functions: functionChecker(of: file),
                function: main,
                declaredAs: signature(returning: .void),
            )
            _ = body.check(block)
        }
        #expect(try stoppedForUntaintedFailure(exit))
    }

    @Test func `a single expression left out where no body is tainted stops the compiler`() async throws {
        let exit = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            // A body whose single expression failed returns nothing.
            let file = parseSource("func f() -> Int { 1 }").file
            guard case .declaration(let declaration) = file.items.first,
                  case .function(let function) = declaration.kind else {
                return
            }

            let body = BodyChecker(
                functions: functionChecker(of: file),
                function: function,
                declaredAs: signature(returning: .int),
            )
            _ = body.statements(returning: nil)
        }
        #expect(try stoppedForUntaintedFailure(exit))
    }

    /// Whether `exit` is that of a process the checker stopped, for a statement it left out of a body that isn't
    /// tainted.
    private func stoppedForUntaintedFailure(_ exit: ExitTest.Result?) throws -> Bool {
        let message = String(decoding: try #require(exit).standardErrorContent, as: UTF8.self)
        return message.contains("a statement whose check fails is left out only of a tainted body")
    }
}

struct FunctionBodiesTests {
    /// The function whose body a test checks, and one whose body it checks meanwhile.
    private let outer = FunctionID(index: 0)
    private let inner = FunctionID(index: 1)

    @Test func `the body being checked is tainted once a check taints it, until its check ends`() {
        // Taint the body halfway through its check.
        let bodies = FunctionBodies()
        var tainted: [Bool] = []
        _ = bodies.check(of: outer, nesting: 1) {
            tainted.append(bodies.isCheckingTaintedBody)
            bodies.taint()
            tainted.append(bodies.isCheckingTaintedBody)
            return BodyCheck()
        }

        // No body is being checked after that, but the one that was stays tainted.
        #expect(tainted == [false, true])
        #expect(!bodies.isCheckingTaintedBody)
        #expect(bodies.isTainted(outer))
    }

    @Test func `of a body checked while another is, only the inner one answers whether it is tainted`() {
        // Check a clean body inside a tainted one.
        let bodies = FunctionBodies()
        var tainted: [Bool] = []
        _ = bodies.check(of: outer, nesting: 1) {
            bodies.taint()
            _ = bodies.check(of: inner, nesting: 1) {
                tainted.append(bodies.isCheckingTaintedBody)
                return BodyCheck()
            }
            tainted.append(bodies.isCheckingTaintedBody)
            return BodyCheck()
        }

        // Each keeps its own answer.
        #expect(tainted == [false, true])
        #expect(bodies.isTainted(outer))
        #expect(!bodies.isTainted(inner))
    }

    @Test func `a body is being checked only until its check ends, whatever is checked meanwhile`() {
        // Ask about the outer body from the inner one, and about both at the end.
        let bodies = FunctionBodies()
        var checking: [Bool] = [bodies.isBeingChecked(outer)]
        _ = bodies.check(of: outer, nesting: 1) {
            _ = bodies.check(of: inner, nesting: 1) {
                checking += [bodies.isBeingChecked(outer), bodies.isBeingChecked(inner)]
                return BodyCheck()
            }
            checking += [bodies.isBeingChecked(outer), bodies.isBeingChecked(inner)]
            return BodyCheck()
        }
        checking += [bodies.isBeingChecked(outer), bodies.isBeingChecked(inner)]
        #expect(checking == [false, true, true, true, false, false, false])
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

    @Test func `code outside every body taints none`() {
        let bodies = FunctionBodies()
        bodies.taint()
        #expect(!bodies.isCheckingTaintedBody)
        #expect(!bodies.isTainted(outer))
    }
}

/// The signature of a module's function that takes nothing and returns `result`.
private func signature(returning result: RayoType) -> Signature {
    Signature(ownName: "f", target: .callee(.function(FunctionID(index: 0))), parameters: [], result: .type(result))
}
