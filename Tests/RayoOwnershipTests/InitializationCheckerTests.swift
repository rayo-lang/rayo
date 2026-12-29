import Testing

struct InitializationCheckerTests {
    @Test func `a use of a local after a move reports that it was moved, at the use`() throws {
        let source = """
            func main() {
                let x = 1
                let y = consume x
                show(x)
            }
            """
        #expect(try errors(in: source) == ["4:10: error[E0302]: 'x' was moved", "3:13: note: moved here"])
    }

    @Test func `an error names a local whose name is a keyword in backticks`() throws {
        let source = """
            func main() {
                let `in` = 1
                let y = consume `in`
                show(`in`)
            }
            """
        #expect(try errors(in: source) == ["4:10: error[E0302]: '`in`' was moved", "3:13: note: moved here"])
    }

    @Test func `a move uses the local as a read does, so moving it again is reported there`() throws {
        let source = """
            func main() {
                let x = 1
                _ = consume x
                _ = consume x
            }
            """
        #expect(try errors(in: source) == ["4:9: error[E0302]: 'x' was moved", "3:9: note: moved here"])
    }

    @Test
    func `a move takes a value only where the local holds one, so a move that is an error takes nothing`() throws {
        // The second move of `x` takes nothing, so the use after it has the same cause as that move, and isn't
        // reported again. Neither is the use of `k` after the move that finds no value in it.
        let source = """
            func main() {
                let k: Int
                let j = consume k
                show(k)
                let x = 1
                _ = consume x
                _ = consume x
                show(x)
            }
            """
        #expect(try errors(in: source) == [
            "3:13: error[E0304]: 'k' isn't initialized",
            "7:9: error[E0302]: 'x' was moved",
            "6:9: note: moved here",
        ])
    }

    @Test func `a compound assignment reads its local after its value, which may assign the local or move it`() throws {
        let source = """
            func main() {
                var x: Int
                x += unsafe {
                    x = 5
                    1
                }
                x += consume x
                show(x)
            }
            """
        #expect(try errors(in: source) == ["7:5: error[E0302]: 'x' was moved", "7:10: note: moved here"])
    }

    @Test func `an assignment gives a moved local a value again`() throws {
        let source = """
            func main() {
                var x = 1
                let y = consume x
                x = 2
                show(x)
                show(y)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [("&Int", "n"), ("Int", "n"), ("mutable &Int", "mutable n")])
    func `a parameter holds its argument from the function's entry, whatever its convention`(
        parameter: borrowing String,
        argument: borrowing String,
    ) throws {
        let source = """
            func main() {
                var n = 1
                f(\(argument))
                show(n)
            }
            func f(_ n: \(parameter)) {
                show(n)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("if c { _ = consume x }", ["5:10: error[E0303]: 'x' may have been moved", "4:16: note: moved here"]),
        (
            "if c { _ = consume x } else { _ = consume x }",
            ["5:10: error[E0302]: 'x' was moved", "4:16: note: moved here", "4:39: note: moved here"],
        ),
    ])
    func `a local moved on some of the paths that join may have been moved, and one moved on all of them was moved`(
        moves: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                let c = true
                let x = 1
                \(moves)
                show(x)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test(arguments: [
        ("_ = consume x", ["5:13: error[E0303]: 'x' may have been moved", "5:13: note: moved here"]),
        ("_ = consume x\n        x = 2", []),
    ])
    func `a move in a loop's body leaves the local without a value on the next pass, unless the body assigns it again`(
        body: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                var n = 0
                var x = 1
                while n < 3 {
                    \(body)
                    n += 1
                }
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a branch's condition and a return's result are uses, and a return's result may be a move`() throws {
        let source = """
            func main() {
                let r = f()
                show(r)
            }
            func f() -> Int {
                let b = true
                let x = 1
                _ = consume b
                _ = consume x
                if b { return 0 }
                return consume x
            }
            """
        #expect(try errors(in: source) == [
            "10:8: error[E0302]: 'b' was moved",
            "8:9: note: moved here",
            "11:12: error[E0302]: 'x' was moved",
            "9:9: note: moved here",
        ])
    }

    @Test func `a block that no path reaches reports nothing`() throws {
        let source = """
            func main() {
                let r = f()
                show(r)
            }
            func f() -> Int {
                let x = 1
                return consume x
                show(x)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `the uses that the same moves reach are reported once, at the first of them in the source`() throws {
        // The outer `if`'s `else` lowers to a block before the inner `if`'s, so the IR has the uses out of order.
        let source = """
            func main() {
                let c = true
                let x = 1
                _ = consume x
                if c {
                    if c { show(x) }
                } else {
                    show(x)
                }
            }
            """
        #expect(try errors(in: source) == ["6:21: error[E0302]: 'x' was moved", "4:9: note: moved here"])
    }

    @Test func `a use that other moves reach is reported again`() throws {
        let source = """
            func main() {
                let c = true
                var x = 1
                if c { _ = consume x }
                show(x)
                x = 2
                _ = consume x
                show(x)
                show(x)
            }
            """
        #expect(try errors(in: source) == [
            "5:10: error[E0303]: 'x' may have been moved",
            "4:16: note: moved here",
            "8:10: error[E0302]: 'x' was moved",
            "7:9: note: moved here",
        ])
    }

    @Test
    func `a use of a local that nothing has assigned since its declaration reports that it isn't initialized`() throws {
        let source = """
            func main() {
                var x: Int
                show(x)
                x = 1
                show(x)
            }
            """
        #expect(try errors(in: source) == ["3:10: error[E0304]: 'x' isn't initialized"])
    }

    @Test(arguments: [
        ("if c { x = 1 }", ["5:10: error[E0305]: 'x' isn't initialized on every path"]),
        ("if c { x = 1 } else { x = 2 }", []),
    ])
    func `a local assigned on some of the paths that join isn't initialized on every path, unlike one assigned on all`(
        assignments: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                let c = true
                var x: Int
                \(assignments)
                show(x)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a local moved on one path and never assigned on the other may have been moved`() throws {
        let source = """
            func main() {
                let c = true
                var x: Int
                if c {
                    x = 1
                    _ = consume x
                }
                show(x)
            }
            """
        #expect(try errors(in: source) == ["8:10: error[E0303]: 'x' may have been moved", "6:13: note: moved here"])
    }

    // The first pass of the body finds that nothing has assigned `x`, and a later pass that the previous one did, so
    // the error is the one the later pass gives.
    @Test func `a loop's body that uses a local before it assigns it reports that it may hold no value`() throws {
        let source = """
            func main() {
                var n = 0
                var x: Int
                while n < 3 {
                    show(x)
                    x = 1
                    n += 1
                }
            }
            """
        #expect(try errors(in: source) == ["5:14: error[E0305]: 'x' isn't initialized on every path"])
    }

    @Test
    func `a declaration in a loop's body leaves the local without a value, whatever the last pass assigned`() throws {
        // Each pass also declares `k` again, so the pass assigns a new `k`, not the last pass's one.
        let source = """
            func main() {
                var n = 0
                while n < 3 {
                    let k = n
                    show(k)
                    var x: Int
                    show(x)
                    x = 1
                    n += 1
                }
            }
            """
        #expect(try errors(in: source) == ["7:14: error[E0304]: 'x' isn't initialized"])
    }

    @Test func `a 'var' may be assigned any number of times, and a 'let' only once on each path`() throws {
        let source = """
            func main() {
                var x = 1
                x = 2
                let k: Int
                k = 1
                k = 2
                k = 3
            }
            """
        #expect(try errors(in: source) == [
            "6:5: error[E0306]: 'k' is a 'let', so it can't be assigned again",
            "7:5: error[E0306]: 'k' is a 'let', so it can't be assigned again",
        ])
    }

    @Test func `a 'let' that a move left without a value was still assigned, so it can't be assigned again`() throws {
        let source = """
            func main() {
                let k: Int
                k = 1
                _ = consume k
                k = 2
            }
            """
        #expect(try errors(in: source) == ["5:5: error[E0306]: 'k' is a 'let', so it can't be assigned again"])
    }

    @Test(arguments: [
        ("while n < 3 {\n        k = 1\n        n += 1\n    }", "5:9"),
        ("if n < 3 { k = 1 }\n    k = 2", "5:5"),
    ])
    func `a 'let' assigned on some of the paths that join, or on an earlier pass of a loop, may have been assigned`(
        assignments: borrowing String,
        position: borrowing String,
    ) throws {
        let source = """
            func main() {
                var n = 0
                let k: Int
                \(assignments)
            }
            """
        #expect(try errors(in: source) == [
            "\(position): error[E0307]: 'k' is a 'let', and may have been assigned already",
        ])
    }

    @Test func `loops in a row, each with its own locals, use each local only where it holds a value`() throws {
        #expect(try errors(in: loopsInARow(3)) == [])
    }

    @Test func `the uses that no assignment reaches since a declaration are reported once for each local`() throws {
        let source = """
            func main() {
                var x: Int
                var y: Int
                show(x)
                show(x)
                show(y)
            }
            """
        #expect(try errors(in: source) == [
            "4:10: error[E0304]: 'x' isn't initialized",
            "6:10: error[E0304]: 'y' isn't initialized",
        ])
    }

    @Test(arguments: [
        ("var s: Shot", ["3:5: error[E0304]: 's' isn't initialized"]),
        (
            "var s = Shot(range: 1, hit: Hit(damage: 2))\n    _ = consume s",
            ["4:5: error[E0302]: 's' was moved", "3:9: note: moved here"],
        ),
    ])
    func `a store to a field uses its local, which must hold the rest of its value`(
        emptying: borrowing String,
        expected: borrowing [String],
    ) throws {
        // The read after the store has the same cause as the store, so the store alone is reported.
        let source = """
            func main() {
                \(emptying)
                s.hit.damage = 9
                show(s)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a store to a field leaves its local holding its value, which a move may then take`() throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                s.range = 9
                _ = consume s
                show(s)
            }
            """
        #expect(try errors(in: source) == ["5:10: error[E0302]: 's' was moved", "4:9: note: moved here"])
    }

    @Test(arguments: [
        ("_ = consume x", "show(x)", "5:10: error[E0302]: 'x' was moved"),
        (
            "_ = consume s.hit.damage", "show(s.hit)",
            "5:10: error[E0309]: 's.hit.damage' was moved out of 's.hit', so 's.hit' can't be used as a whole",
        ),
    ])
    func `an access begun on a place uses it, as a read does`(
        move: borrowing String,
        access: borrowing String,
        error: borrowing String,
    ) throws {
        let source = """
            func main() {
                let x = 1
                let s = Shot(range: 1, hit: Hit(damage: 2))
                \(move)
                \(access)
            }
            """
        #expect(try errors(in: source) == [copy error, "4:9: note: moved here"])
    }

    @Test func `the moves an error notes come in source order, whatever the order of their blocks`() throws {
        // The outer `if`'s `else` lowers to a block before the inner `if`'s, so the IR has the moves out of order.
        let source = """
            func main() {
                let c = true
                let x = 1
                if c {
                    if c { _ = consume x }
                } else {
                    _ = consume x
                }
                show(x)
            }
            """
        #expect(try errors(in: source) == [
            "9:10: error[E0303]: 'x' may have been moved",
            "5:20: note: moved here",
            "7:13: note: moved here",
        ])
    }

    @Test(arguments: [
        ("if c { return }", "5:10"),
        ("if c {\n        x = 1\n        return\n    }", "8:10"),
    ])
    func `a path that returns doesn't reach the code after it, so a local only that path assigns holds no value there`(
        branch: borrowing String,
        use: borrowing String,
    ) throws {
        let source = """
            func main() {
                let c = true
                var x: Int
                \(branch)
                show(x)
            }
            """
        #expect(try errors(in: source) == ["\(use): error[E0304]: 'x' isn't initialized"])
    }

    @Test(arguments: [
        "if c { x = 1 } else { return }",
        // A `while true` leaves only through its `break`.
        "while true {\n        if c {\n            x = 1\n            break\n        }\n    }",
    ])
    func `a local that every path to a use assigns holds a value there, though another path returns or loops`(
        assignment: borrowing String,
    ) throws {
        let source = """
            func main() {
                let c = true
                var x: Int
                \(assignment)
                show(x)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        // A loop that assigns the local in its body.
        ("while n < 3 {\n        x = 1\n        n += 1\n    }", "9:10"),
        // A loop whose body may `continue` before it assigns the local.
        ("while n < 3 {\n        n += 1\n        if c { continue }\n        x = 1\n    }", "10:10"),
        // A `while true` whose body may `break` before it assigns the local, and does after.
        ("while true {\n        if c { break }\n        x = 1\n        break\n    }", "10:10"),
    ])
    func `a loop may leave without assigning a local its body assigns, so the local isn't initialized on every path`(
        loop: borrowing String,
        use: borrowing String,
    ) throws {
        let source = """
            func main() {
                let c = true
                var n = 0
                var x: Int
                \(loop)
                show(x)
            }
            """
        #expect(try errors(in: source) == ["\(use): error[E0305]: 'x' isn't initialized on every path"])
    }

    @Test func `a 'let' assigned once on each of the paths that join was assigned once`() throws {
        let source = """
            func main() {
                let c = true
                let k: Int
                if c { k = 1 } else { k = 2 }
                show(k)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        // A `while true` leaves only through its `break`.
        ("true", "8:10: error[E0302]: 'x' was moved"),
        ("c", "8:10: error[E0303]: 'x' may have been moved"),
    ])
    func `a 'break' after a move leaves the loop without the local's value`(
        condition: borrowing String,
        error: borrowing String,
    ) throws {
        let source = """
            func main() {
                let c = true
                let x = 1
                while \(condition) {
                    _ = consume x
                    break
                }
                show(x)
            }
            """
        #expect(try errors(in: source) == [copy error, "5:13: note: moved here"])
    }

    @Test(arguments: [
        (
            "_ = consume x\n            continue",
            ["6:14: error[E0303]: 'x' may have been moved", "9:17: note: moved here"],
        ),
        ("_ = consume x", []),
    ])
    func `a 'continue' after a move goes back to the loop's header without the local's value`(
        leaving: borrowing String,
        expected: borrowing [String],
    ) throws {
        // The body reads the local, then may move it and `continue` past the assignment that gives it a value again.
        let source = """
            func main() {
                let c = true
                var n = 0
                var x = 1
                while n < 3 {
                    show(x)
                    n += 1
                    if c {
                        \(leaving)
                    }
                    x = 5
                }
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `the uses in a loop that the same moves reach are reported once, at the first of them in the source`()
        throws {
        // The header's read and the body's move both come after the move the last pass made.
        let source = """
            func main() {
                var x = 1
                while x > 0 {
                    let y = consume x
                }
            }
            """
        #expect(try errors(in: source) == ["3:11: error[E0303]: 'x' may have been moved", "4:17: note: moved here"])
    }

    @Test(arguments: [
        ("keep(consume h)", 10),
        ("_ = Shot(range: 1, hit: consume h)", 29),
        ("_ = [consume h, copy k]", 10),
        ("let a: [2 of Hit] = .init(repeating: consume h)\n    _ = consume a", 42),
    ])
    func `a place moved into an argument or an array literal can't be used after it, and one copied there can`(
        statement: borrowing String,
        column: borrowing Int,
    ) throws {
        let source = """
            func main() {
                let k = Hit(damage: 1)
                let h = Hit(damage: 2)
                \(statement)
                show(k)
                show(h)
            }
            func keep(_ h: Hit) { show(h) }
            """
        let line = statement.contains("\n") ? 7 : 6
        #expect(try errors(in: source) == ["\(line):10: error[E0302]: 'h' was moved", "4:\(column): note: moved here"])
    }

    @Test(arguments: ["h", "copy h"])
    func `a place that '.init(repeating:)' takes bare, or a copy of, keeps its value`(
        element: borrowing String,
    ) throws {
        let source = """
            func main() {
                let h = Hit(damage: 1)
                let a: [2 of Hit] = .init(repeating: \(element))
                _ = h.damage + a[0].damage
            }
            """
        #expect(try errors(in: source) == [])
    }
}

/// A `main` that runs `loops` loops one after another. Each counts its own `c` up to eight, and on each pass declares
/// its own `let` `v`, gives it twice the count, and shows it.
private func loopsInARow(_ loops: borrowing Int) -> String {
    let loops = (0..<loops).map { loop in
        """
            var c\(loop) = 0
            while c\(loop) < 8 {
                let v\(loop) = c\(loop) * 2
                show(v\(loop))
                c\(loop) += 1
            }
        """
    }
    return "func main() {\n\(loops.joined(separator: "\n"))\n}"
}
