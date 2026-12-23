import RayoDiagnostics
import Testing

@Suite("A body that is one 'if', 'when' or 'unsafe { }'")
struct LoneConstructBodyTests {
    @Test("returns its value where the function declares a result", arguments: [
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { if n < 0 { -1 } else { 1 } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { if n < 0 { -1 } else if n == 0 { 0 } else { 1 } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { if n < 0 { return -1 } else { 1 } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { when m { .on { 1 } .off { 0 } } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { when m { .on { return 1 } .off { 0 } } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { unsafe { copy p.pointee } }",
        "func f(_ n: Int, _ m: Mode, _ p: *Int) -> Int { unsafe { if n < 0 { copy p.pointee } else { 1 } } }",
    ])
    func returnsItsValue(function: String) {
        #expect(errors(program(function)) == [])
    }

    @Test("returns a value of the declared type, and each branch of another type is reported", arguments: [
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { true } else { 1 } }",
        "func f(_ n: Int, _ m: Mode) -> Int { when m { .on { true } .off { 1 } } }",
        "func f(_ n: Int, _ m: Mode) -> Int { unsafe { true } }",
    ])
    func returnsTheDeclaredType(function: String) {
        let source = program(function)
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.typeMismatch(expected: "Int", found: "Bool")])
        #expect(coveredText(reported, in: source) == ["true"])
    }

    @Test("ends in the value Void where a branch ends in a call that returns nothing", arguments: [
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { return -1 } else { print(1) } }",
        "func f(_ n: Int, _ m: Mode) -> Int { when m { .on { return 1 } .off { print(1) } } }",
        "func f(_ n: Int, _ m: Mode) -> Int { unsafe { print(1) } }",
    ])
    func endsInVoid(function: String) {
        let source = program(function)
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.typeMismatch(expected: "Int", found: "Void")])
        #expect(coveredText(reported, in: source) == ["print(1)"])
    }

    @Test("is a statement where the function declares no result, so its value is unused", arguments: [
        "func f(_ n: Int, _ m: Mode) { if n < 0 { 5 } else { print(1) } }",
        "func f(_ n: Int, _ m: Mode) { when m { .on { 5 } .off { print(1) } } }",
        "func f(_ n: Int, _ m: Mode) { unsafe { 5 } }",
        "func f(_ n: Int, _ m: Mode) -> Void { if n < 0 { 5 } else { print(1) } }",
        "func f(_ n: Int, _ m: Mode) -> Void { when m { .on { 5 } .off { print(1) } } }",
        "func f(_ n: Int, _ m: Mode) -> Void { unsafe { 5 } }",
    ])
    func isAStatement(function: String) {
        let source = program(function)
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.unusedValue(type: "Int", drop: .bare)])
        #expect(coveredText(reported, in: source) == ["5"])
    }

    @Test("may call its own function where the function declares no result", arguments: [
        "func walk(_ s: Bool, _ m: Mode) { if s { walk(false, m) } else { } }",
        "func walk(_ s: Bool, _ m: Mode) { when m { .on { walk(false, m) } .off { } } }",
        "func walk(_ s: Bool, _ m: Mode) { unsafe { walk(false, m) } }",
    ])
    func mayRecurse(function: String) {
        #expect(errors(program(function)) == [])
    }

    @Test("gives a function without '->' its type from inside parentheses, as any other expression does", arguments: [
        "func f(_ m: Mode) { (if m == .on { 1 } else { 2 }) }",
        "func f(_ m: Mode) { (when m { .on { 1 } .off { 2 } }) }",
        "func f(_ m: Mode) { (unsafe { 1 }) }",
    ])
    func parenthesized(function: String) {
        #expect(errors(program(function + "\nfunc g(_ m: Mode) -> Int { f(m) }")) == [])
    }

    @Test("has no value to return where every path through it returns already", arguments: [
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { return -1 } else { return 1 } }",
        "func f(_ n: Int, _ m: Mode) -> Int { when m { .on { return 1 } .off { return 0 } } }",
        "func f(_ n: Int, _ m: Mode) -> Int { unsafe { return 1 } }",
    ])
    func leavesOnEveryPath(function: String) {
        #expect(errors(program(function)) == [])
    }

    @Test("reaches the function's end where no path through it ends in a value", arguments: [
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { return 1 } }",
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { return 1 } else { } }",
        "func f(_ n: Int, _ m: Mode) -> Int { if n < 0 { return 1 } else if n > 0 { return 2 } }",
        "func f(_ n: Int, _ m: Mode) -> Int { when m { .on { return 1 } .off { } } }",
        "func f(_ n: Int, _ m: Mode) -> Int { unsafe { let x = n; _ = x } }",
        "func f(_ n: Int, _ m: Mode) -> Int { unsafe { if n < 0 { return 1 } } }",
    ])
    func reachesTheEnd(function: String) {
        #expect(errors(program(function)) == [.missingReturn(signature: "f(_: Int, _: Mode)")])
    }

    /// A program that declares `function`, and an enum it takes.
    private func program(_ function: String) -> String {
        "func main() {}\nenum Mode {\n    case on\n    case off\n}\n\(function)\n"
    }
}
