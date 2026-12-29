import RayoDiagnostics
import Testing

struct `A keyword in backticks` {
    @Test func `names what it declares, wherever a name may stand`() {
        let source = """
            struct `struct`(var `in`: Int, let `is`: Bool) {
                static func `func`() -> `struct` { `struct`(in: 1, `is`: true) }
                mutating func `mutating`(`in` x: Int) { `in` = `in` + x }
            }
            enum `enum` { case `nil`, `some`(`for`: Int), `of`(Int) }
            func `for`(`let`: `struct`, _ `var`: `enum`) -> Int {
                when &`var` {
                    .nil { 0 }
                    .`some`(for: `try`) { `try` + `let`.in }
                    .of(n) { n }
                }
            }
            func main() {
                var `let` = `struct`.func()
                `let`.mutating(in: 2)
                for `if` in [1, 2] { print(`if`) }
                print(`let`.`in`)
                print(`for`(let: consume `let`, .`nil`))
            }
            """
        #expect(errorLines(source) == [])
    }

    @Test func `is told apart from 'self' and 'Self' in a method's body`() {
        let source = """
            struct `Self`(let b: Bool)
            struct S(let n: Int) {
                func f(`self`: Bool, other: `Self`) -> Int {
                    print(`self`)
                    print(other.b)
                    let made: `Self` = `Self`(b: true)
                    print(made.b)
                    return self.n + Self(n: 1).n
                }
            }
            func main() { print(S(n: 1).f(self: true, other: `Self`(b: false))) }
            """
        #expect(errorLines(source) == [])
        #expect(errorLines("func main() { `self` }") == ["1:15: error[E0206]: '`self`' isn't declared"])
        #expect(errorLines("func f(x: `Self`) {}\nfunc main() {}") == [
            "1:11: error[E0205]: '`Self`' isn't a type",
        ])
    }

    @Test func `is told apart from a type's 'init' and 'deinit'`() {
        let source = """
            struct S(let n: Int) {
                static func `init`() -> Bool { true }
                func `deinit`() -> Bool { true }
                deinit { print(n) }
            }
            enum E { case `init` }
            func main() {
                print(S.`init`())
                let e: E = .`init`
                _ = e
                let s = S(n: 1)
                print(s.`deinit`())
                s.deinit()
            }
            """
        #expect(errorLines(source) == [
            "13:7: error[E0449]: a 'deinit' is never called by name; write 'consume s' to destroy the value",
        ])
    }

    @Test(arguments: [
        ("print(`nil`)", "3:7: error[E0206]: '`nil`' isn't declared"),
        ("let `in` = 1\nlet `in` = 2", "4:5: error[E0207]: '`in`' is already declared"),
        ("let `in` = 1\nprint(`in`.is)", "4:12: error[E0244]: Int has no field '`is`'"),
        ("`for`(1)", "3:1: error[E0210]: '`for`' takes 2 arguments, but the call passes 1"),
        ("`for`(1, 2)", "3:7: error[E0228]: expected 'in:' before the argument, found no label"),
        ("_ = `is`(1, if: 2)", "3:10: error[E0228]: expected 'as:' before the argument, found no label"),
        ("_ = `is`(as: 1, if: 2, as: 3)", "3:24: error[E0246]: the call gives the field '`as`' more than once"),
        ("_ = `is`(if: 1, as: 2)", "3:17: error[E0247]: '`as`' must come before '`if`'"),
        ("_ = `is`(as: 1)", "3:5: error[E0245]: the call leaves out the field '`if`'"),
        ("_ = `is`(as: 1, if: true)", "3:21: error[E0248]: the field '`if`' takes Int, found Bool"),
        ("let x: `is` = 1", "3:15: error[E0213]: expected `is`, found Int"),
        ("print(`is`(as: 1, if: 2).nil)", "3:26: error[E0244]: `is` has no field '`nil`'"),
        ("let e: E = .for", "3:12: error[E0270]: E has no member '`for`'"),
        ("let e = E.nil\nwhen &e { .b { } }", "4:6: error[E0321]: 'when' leaves out .`nil`"),
    ])
    func `is in backticks in an error that names it, and not in one that shows a label`(
        statement: String,
        expected: String,
    ) {
        let source = """
            func `for`(in x: Int, _ y: Int) {}; struct `is`(let `as`: Int, let `if`: Int); enum E { case `nil`, b }
            func main() {
            \(statement)
            }
            """
        #expect(errorLines(source) == [expected])
    }
}

/// The errors and warnings that `source` reports, each as its position, code and message.
private func errorLines(_ source: String) -> [String] {
    diagnostics(source).map(\.description)
}
