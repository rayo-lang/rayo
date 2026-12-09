import Testing

@Suite("Running the ownership checks over a program")
struct OwnershipCheckTests {
    @Test
    func `a use of a borrowed parameter after a move out of it isn't reported again as a use after a move`() throws {
        let source = """
            func main() {
                let n = 1
                f(n)
            }
            func f(_ n: &Int) {
                _ = consume n
                show(n)
            }
            """
        #expect(try errors(in: source) == [
            "6:9: error[E0301]: can't move the borrowed parameter 'n'; write 'copy' before it to take a copy",
        ])
    }

    @Test func `a 'let' assigned twice isn't reported again for the first value, which no code reads`() throws {
        let source = """
            func main() {
                let k: Int
                k = 1
                k = 2
                show(k)
            }
            """
        #expect(try errors(in: source) == ["4:5: error[E0306]: 'k' is a 'let', so it can't be assigned again"])
    }

    @Test func `a use of a local that holds no value isn't reported again for conflicting accesses`() throws {
        let source = """
            func main() {
                var x: Int
                change(mutable x, x)
            }
            """
        // Both accesses use `x` with the same cause, so only the first is reported.
        #expect(try errors(in: source) == ["3:20: error[E0304]: 'x' isn't initialized"])
    }

    @Test func `a function whose accesses conflict isn't checked for values no code reads`() throws {
        // No code reads `y`.
        let source = """
            func main() {
                var x = 1
                change(mutable x, x)
                let y = 1
            }
            """
        #expect(try errors(in: source) == [
            "3:23: error[E0312]: 'x' can't be used while 'x' is mutably borrowed",
            "3:20: note: mutably borrowed here",
        ])
    }

    @Test func `a function a check fails has no body, and one that passes has its accesses' ends written in`() throws {
        // No code reads `y`.
        let source = """
            func main() {
                failing()
                passing()
            }
            func failing() {
                let y = 1
            }
            func passing() {
                let x = 1
                show(x)
            }
            """
        let (program, errors) = try checked(source)
        let failing = try program.function(named: "failing()")
        #expect(errors.mapValues { $0.map(\.description) } == [
            failing: ["6:9: error[E0308]: the value assigned to 'y' is never read"],
        ])
        #expect(program.bodies[failing] == nil)
        #expect(try ended("passing()", in: source) == """
            func "main.passing()"() -> Void {
              let %0 x: Int
            bb0:
              declare %0
              %0 = operand 1
              begin a0 read %0
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %0
              return
            }
            """)
    }

    @Test func `each function's errors come under its ID, in source order, and a function without any has none`()
        throws {
        // No code reads `a` or `b`. The outer `if`'s `else` lowers to a block before the inner `if`'s, so the IR has
        // the stores to them out of order.
        let source = """
            func main() {
                early()
                late()
                clean()
            }
            func early() {
                let y = 1
            }
            func late() {
                let c = true
                if c {
                    if c { let a = 1 }
                } else {
                    let b = 2
                }
            }
            func clean() {}
            """
        let (program, errors) = try checked(source)
        #expect(errors.mapValues { $0.map(\.description) } == [
            try program.function(named: "early()"): ["7:9: error[E0308]: the value assigned to 'y' is never read"],
            try program.function(named: "late()"): [
                "12:20: error[E0308]: the value assigned to 'a' is never read",
                "14:13: error[E0308]: the value assigned to 'b' is never read",
            ],
        ])
    }

    @Test func `a function of turns that each work out a new value from the old one passes every check`() throws {
        #expect(try errors(in: turns(3)) == [])
    }
}

/// A `main` that takes `rounds` turns at storing in `s` a new value worked out from the old one through a `let` of the
/// turn's own, then shows `s`.
private func turns(_ rounds: Int) -> String {
    let turns = (0..<rounds).map { round in
        "    let x\(round) = double(s) + \(round)\n    s = x\(round)"
    }
    return "func main() {\n    var s = 0\n\(turns.joined(separator: "\n"))\n    show(s)\n}"
}
