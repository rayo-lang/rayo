import Testing

struct FieldMoveTests {
    @Test func `a field moved out of a local leaves its other fields readable, and itself unreadable`() throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                let h = consume s.hit
                show(s.range)
                show(s.hit.damage)
                show(h)
            }
            """
        #expect(try errors(in: source) == ["5:10: error[E0302]: 's.hit' was moved", "3:13: note: moved here"])
    }

    @Test(arguments: [
        ("s.hit", "show(s)", "4:10: error[E0309]: 's.hit' was moved out of 's', so 's' can't be used as a whole"),
        ("s.hit", "_ = consume s", "4:9: error[E0309]: 's.hit' was moved out of 's', so 's' can't be used as a whole"),
        (
            "s.hit.damage", "show(s.hit)",
            "4:10: error[E0309]: 's.hit.damage' was moved out of 's.hit', so 's.hit' can't be used as a whole",
        ),
        (
            "s.hit.damage", "show(s)",
            "4:10: error[E0309]: 's.hit.damage' was moved out of 's', so 's' can't be used as a whole",
        ),
    ])
    func `a place that a field was moved out of can't be read or moved whole, and the error names the field`(
        moved: borrowing String,
        use: borrowing String,
        error: borrowing String,
    ) throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                _ = consume \(moved)
                \(use)
            }
            """
        #expect(try errors(in: source) == [copy error, "3:9: note: moved here"])
    }

    @Test(arguments: [
        ("s.hit", "s.hit = Hit(damage: 3)"),
        ("s.hit.damage", "s.hit.damage = 3"),
        ("s.hit.damage", "s.hit = Hit(damage: 3)"),
    ])
    func `assigning a moved field, or a field that holds it, makes the local whole again`(
        moved: borrowing String,
        assignment: borrowing String,
    ) throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                _ = consume \(moved)
                \(assignment)
                _ = consume s
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a local that is declared and never used needs no value`() throws {
        let source = """
            func main() {
                var x: Int
                var b: Bool
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("var a: [2 of Hit]", ["3:5: error[E0304]: 'a' isn't initialized"]),
        (
            "var a = [Hit(damage: 7), Hit(damage: 7)]\n    _ = consume a",
            ["4:5: error[E0302]: 'a' was moved", "3:9: note: moved here"],
        ),
    ])
    func `a store to an element uses its array, which must hold a value`(
        emptying: borrowing String,
        expected: borrowing [String],
    ) throws {
        // The read after the store has the same cause, so the store alone is reported.
        let source = """
            func main() {
                \(emptying)
                a[0] = Hit(damage: 9)
                show(a[0].damage)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a compound assignment to an element uses its array, which must hold a value`() throws {
        // The use, the store and the read after them have the same cause, so the use alone is reported.
        let source = """
            func main() {
                var a: [2 of Hit]
                a[0].damage += 1
                show(a[0].damage)
            }
            """
        #expect(try errors(in: source) == ["3:5: error[E0304]: 'a' isn't initialized"])
    }

    @Test(arguments: [("s", "s.hit.damage"), ("a", "a[0].damage")])
    func `a read of a part of a moved local, a field or an element, reports that the local was moved`(
        local: borrowing String,
        part: borrowing String,
    ) throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                let a = [Hit(damage: 7), Hit(damage: 7)]
                _ = consume \(local)
                show(\(part))
            }
            """
        #expect(try errors(in: source) == ["5:10: error[E0302]: '\(local)' was moved", "4:9: note: moved here"])
    }

    @Test(arguments: [
        ("show(h)", ["6:17: error[E0303]: 's.hit' may have been moved", "6:17: note: moved here"]),
        ("s.hit = consume h", []),
    ])
    func `a field moved in a loop's body may have been moved on the next pass, unless the body assigns it again`(
        afterMove: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                var n = 0
                var s = Shot(range: 1, hit: Hit(damage: 2))
                show(s.range)
                while n < 3 {
                    let h = consume s.hit
                    \(afterMove)
                    n += 1
                }
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a compound assignment's use comes before its store, so the errors about both come in that order`()
        throws {
        // `k`, a `let`, was assigned on one path only.
        let source = """
            func main() {
                let c = true
                let k: Int
                if c { k = 1 }
                k += 1
            }
            """
        #expect(try errors(in: source) == [
            "5:5: error[E0305]: 'k' isn't initialized on every path",
            "5:5: error[E0307]: 'k' is a 'let', and may have been assigned already",
        ])
    }

    @Test func `a field is assigned only where the field that holds it holds a value`() throws {
        // The read has the same cause as the store, so the store alone is reported.
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                _ = consume s.hit
                s.hit.damage = 3
                show(s.hit.damage)
            }
            """
        #expect(try errors(in: source) == ["4:5: error[E0302]: 's.hit' was moved", "3:9: note: moved here"])
    }

    @Test func `assigning the whole local after a field was moved out of it makes it whole again`() throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                _ = consume s.hit
                s = Shot(range: 3, hit: Hit(damage: 4))
                show(s.hit.damage)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        (
            "show(s)",
            [
                "5:10: error[E0310]: 's.hit' may have been moved out of 's', so 's' can't be used as a whole",
                "4:16: note: moved here",
            ],
        ),
        ("show(s.hit.damage)", ["5:10: error[E0303]: 's.hit' may have been moved", "4:16: note: moved here"]),
        ("show(s.range)", []),
    ])
    func `a field moved on some of the paths that join may have been moved, and so its local may be partly moved`(
        use: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                let c = true
                let s = Shot(range: 1, hit: Hit(damage: 2))
                if c { _ = consume s.hit }
                \(use)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a field moved on every path that joins was moved`() throws {
        let source = """
            func main() {
                let c = true
                let s = Shot(range: 1, hit: Hit(damage: 2))
                if c { _ = consume s.hit } else { _ = consume s.hit }
                show(s.hit.damage)
            }
            """
        #expect(try errors(in: source) == [
            "5:10: error[E0302]: 's.hit' was moved",
            "4:16: note: moved here",
            "4:43: note: moved here",
        ])
    }

    @Test(arguments: [
        ("_ = consume s\n    show(s.range)", ["6:10: error[E0302]: 's' was moved", "5:9: note: moved here"]),
        (
            "_ = consume s.hit\n    _ = consume s",
            [
                "6:9: error[E0309]: 's.hit' was moved out of 's', so 's' can't be used as a whole",
                "5:9: note: moved here",
            ],
        ),
        ("_ = consume s.hit\n    show(s.range)", []),
    ])
    func `a parameter that owns its argument is moved, whole or in part, as a local is`(
        statements: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                f(Shot(range: 1, hit: Hit(damage: 2)))
            }
            func f(_ s: Shot) {
                \(statements)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a field taken from a copy moves out of the copy, so what was copied keeps its field`() throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                let h = (copy s).hit
                show(h)
                show(s.hit)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a field taken from a copy of a borrowed parameter moves out of the copy`() throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                let h = hit(s)
                show(h)
            }
            func hit(_ s: &Shot) -> Hit { (copy s).hit }
            """
        #expect(try errors(in: source) == [])
    }
}
