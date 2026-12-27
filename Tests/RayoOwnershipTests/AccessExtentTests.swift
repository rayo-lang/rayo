import Testing

@Suite("Where accesses end, and which of them conflict")
struct AccessExtentTests {
    @Test func `a modify access and a read access of one place, live across one call, conflict`() throws {
        // The modify access is still live where the read access begins.
        let source = """
            func main() {
                var x = 1
                change(mutable x, x)
            }
            """
        #expect(try errors(in: source) == [
            "3:23: error[E0312]: 'x' can't be used while 'x' is mutably borrowed",
            "3:20: note: mutably borrowed here",
        ])
    }

    @Test func `accesses to two fields of one value don't conflict, whatever they do`() throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                change(mutable s.range, s.hit)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `accesses to two elements at different indices the source writes don't conflict, whatever they do`()
        throws {
        let source = """
            func main() {
                var a = [Hit(damage: 1), Hit(damage: 2)]
                change(mutable a[0].damage, a[1])
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("a[i].damage", "a[1]", "'a[1]' can't be used while 'a' is mutably borrowed"),
        ("a[1].damage", "a[i]", "'a' can't be used while 'a[1].damage' is mutably borrowed"),
        ("a[0].damage", "a[0]", "'a[0]' can't be used while 'a[0].damage' is mutably borrowed"),
    ])
    func `accesses to two elements of one array conflict, unless the source writes both indices and they differ`(
        changed: borrowing String,
        read: borrowing String,
        message: borrowing String,
    ) throws {
        let source = """
            func main() {
                var a = [Hit(damage: 1), Hit(damage: 2)]
                let i: UInt = 1
                change(mutable \(changed), \(read))
            }
            """
        #expect(try errors(in: source) == ["4:33: error[E0312]: \(message)", "4:20: note: mutably borrowed here"])
    }

    @Test func `two read accesses of one place don't conflict`() throws {
        let source = """
            func main() {
                let x = 1
                g(x, x)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        // An assignment to a value that holds the place, or to a field inside it, changes what the access reads.
        ("s = Shot(range: 3, hit: Hit(damage: 4))", "4:5: error[E0313]: 's' can't change while 's.hit' is borrowed"),
        ("s.hit.damage = 3", "4:5: error[E0313]: 's.hit.damage' can't change while 's.hit' is borrowed"),
        // So does a move out of the place.
        ("let h = consume s.hit", "4:13: error[E0314]: 's.hit' can't be moved while 's.hit' is borrowed"),
    ])
    func `a change to a place that a live read access overlaps conflicts with it`(
        change: borrowing String,
        error: borrowing String,
    ) throws {
        // `r`'s value depends on the borrow of `s.hit`, so the borrow is live until the last read of `r`.
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                ref let r = &s.hit
                \(change)
                show(r.damage)
            }
            """
        #expect(try errors(in: source) == [copy error, "3:17: note: borrowed here"])
    }

    @Test(arguments: ["", "if x > 0 { show(y) }", "while y > 0 { show(y) }"])
    func `a change conflicts with each borrow still live, in the order they began, whatever code comes between`(
        between: borrowing String,
    ) throws {
        // The first borrow of `x` ends at its last use, and the borrow of `y` lies apart from the change.
        let source = """
            func main() {
                var x = 1
                let y = 2
                ref let a = &x
                ref let b = &x
                ref let other = &y
                ref let c = &x
                ref let d = &x
                show(a)
                \(between)
                x = 3
                g(b, c)
                g(d, other)
            }
            """
        #expect(try errors(in: source) == [
            "11:5: error[E0313]: 'x' can't change while 'x' is borrowed",
            "5:17: note: borrowed here",
            "7:17: note: borrowed here",
            "8:17: note: borrowed here",
        ])
    }

    @Test(arguments: [
        // The access to `r.damage` that the call passes keeps the borrow of `h` live at the call's move.
        ("pair(r.damage, consume h.damage)", 20),
        // The access to `r.damage` that the call passes begins before the call moves `h.damage` out.
        ("sum(consume h.damage, r.damage)", 9),
        // The same move in a statement of its own, before the access to `r.damage` begins.
        ("let m = consume h.damage\n    pair(r.damage, m)", 13),
    ])
    func `a move conflicts with a borrow that a value later code reads depends on`(
        statements: borrowing String,
        moveColumn: borrowing Int,
    ) throws {
        let source = """
            func main() {
                var h = Hit(damage: 1)
                ref let r = &h
                \(statements)
            }
            func pair(_ a: &Int, _ b: Int) { show(b) }
            func sum(_ a: Int, _ b: &Int) { g(a, b) }
            """
        #expect(try errors(in: source) == [
            "4:\(moveColumn): error[E0314]: 'h.damage' can't be moved while 'h' is borrowed",
            "3:17: note: borrowed here",
        ])
    }

    @Test func `a copy for a call that lends its place for change is read before the access, so conflicts with none`()
        throws {
        // A call reads the operands it copies before the accesses it passes begin.
        let source = """
            func main() {
                var x = 1
                set(mutable x, x)
            }
            func set(_ a: mutable &Int, _ b: Int) { a = b }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a change to a place before an access to it begins conflicts with none`() throws {
        // A branch of the second argument assigns `x` before the call's access to `x` begins.
        let source = """
            func main() {
                var x = 1
                pair(x, if x > 0 {
                    x = 2
                    1
                } else {
                    3
                })
            }
            func pair(_ a: &Int, _ b: Int) { show(b) }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a change after an access's last use, or a store of what its call gives, conflicts with none`() throws {
        let source = """
            func main() {
                var x = 1
                x = double(x)
                show(x)
                x = 2
                show(x)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `an access that nothing uses ends where it begins, so a change after it conflicts with none`() throws {
        // No code reads `r`, so the borrow it holds is over before `y` changes.
        let source = """
            func main() {
                var y = 1
                ref let r = &y
                y = 2
                show(y)
            }
            """
        #expect(try errors(in: source) == ["3:13: error[E0308]: the value assigned to 'r' is never read"])
    }

    @Test func `an access ends after its last use, the latest begun first`() throws {
        let source = """
            func main() {
                let x = 1
                let y = 2
                g(x, x)
                show(y)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 x: Int
              let %1 y: Int
            bb0:
              declare %0
              %0 = operand 1
              declare %1
              %1 = operand 2
              begin a0 read %0
              begin a1 read %0
              _ = call "main.g(_: &Int, _: &Int)"(a0, a1)
              end a1
              end a0
              retire %0
              begin a2 read %1
              _ = call "main.show(_: &Int)"(a2)
              end a2
              retire %1
              return
            }
            """)
    }

    @Test func `an access live into one branch only ends there after its use, and as the other branch starts`() throws {
        // `r`'s value depends on the borrow of `x`, `a0`, so the borrow ends where `r` is last read.
        let source = """
            func main() {
                let c = true
                let x = 1
                ref let r = &x
                if c { show(r) }
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 x: Int
              ref %2 r: Int
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = operand 1
              declare %2
              begin a0 read %1
              %2 = call builtin ptr(to: &Int)(a0)
              depend %2 on a0
              branch read %0, bb1, bb2
            bb1:
              retire %0
              begin a1 read *%2
              retire %2
              _ = call "main.show(_: &Int)"(a1)
              end a1
              end a0
              retire %1
              goto bb3
            bb2:
              retire %0
              retire %2
              end a0
              retire %1
              goto bb3
            bb3:
              return
            }
            """)
    }

    @Test func `an access left on the way into a block that other paths enter ends in a block on that way`() throws {
        // The loop's header goes on to the body, which reads `r`, or straight to the code after the loop, which the
        // `break` goes on to as well. So the header's way there gets a block of its own, `bb5`, that ends the borrow.
        let source = """
            func main() {
                let c = true
                let x = 1
                ref let r = &x
                while c {
                    show(r)
                    break
                }
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 x: Int
              ref %2 r: Int
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = operand 1
              declare %2
              begin a0 read %1
              %2 = call builtin ptr(to: &Int)(a0)
              depend %2 on a0
              goto bb1
            bb1:
              branch read %0, bb2, bb5
            bb2:
              retire %0
              begin a1 read *%2
              retire %2
              _ = call "main.show(_: &Int)"(a1)
              end a1
              end a0
              retire %1
              goto bb3
            bb3:
              return
            bb4:
              goto bb1
            bb5:
              retire %0
              retire %2
              end a0
              retire %1
              goto bb3
            }
            """)
    }

    @Test func `an access begun in a loop's body ends in the body, on each pass`() throws {
        let source = """
            func main() {
                var n = 0
                while n < 3 {
                    show(n)
                    n += 1
                }
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              var %0 n: Int
              temp %1: Bool
            bb0:
              declare %0
              %0 = operand 0
              goto bb1
            bb1:
              declare %1
              %1 = less read %0, 3
              branch read %1, bb2, bb3
            bb2:
              retire %1
              begin a0 read %0
              _ = call "main.show(_: &Int)"(a0)
              end a0
              %0 = add read %0, 1
              goto bb1
            bb3:
              retire %0
              retire %1
              return
            }
            """)
    }

    @Test(arguments: [
        "both(mutable s.range, mutable s.hit.damage)",
        "both(mutable a[0], mutable a[1])",
        "heal(mutable s, x)",
        "bump(mutable x)\n    bump(mutable x)",
    ])
    func `calls that change disjoint places, or one place after another, don't conflict`(
        statement: borrowing String,
    ) throws {
        #expect(try errors(in: changing(statement)) == [])
    }

    @Test(arguments: [
        ("both(mutable x, mutable x)", 29, "'x' can't be used while 'x' is mutably borrowed"),
        ("both(mutable a[i], mutable a[j])", 32, "'a' can't be used while 'a' is mutably borrowed"),
        ("heal(mutable s, s.range)", 21, "'s.range' can't be used while 's' is mutably borrowed"),
    ])
    func `a call that changes one place twice, or reads a part of what it changes, conflicts`(
        statement: borrowing String,
        column: borrowing Int,
        message: borrowing String,
    ) throws {
        #expect(try errors(in: changing(statement)) == [
            "7:\(column): error[E0312]: \(message)",
            "7:18: note: mutably borrowed here",
        ])
    }
}

/// A program whose `main` runs `statement`, on its seventh line, after locals for it to change, and reads each local
/// after it.
private func changing(_ statement: borrowing String) -> String {
    """
    func main() {
        var x = 1
        var s = Shot(range: 1, hit: Hit(damage: 2))
        var a = [1, 2]
        let i: UInt = 0
        let j: UInt = 1
        \(statement)
        show(x)
        show(s)
        _ = a[i] + a[j]
    }
    func bump(_ n: mutable &Int) { n += 1 }
    func both(_ m: mutable &Int, _ n: mutable &Int) { m += n }
    func heal(_ s: mutable &Shot, _ n: &Int) { s.range += n }
    """
}
