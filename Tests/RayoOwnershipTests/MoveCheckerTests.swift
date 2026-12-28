import Testing

struct MoveCheckerTests {
    @Test func `a move out of a borrowed parameter is reported at the move`() throws {
        let source = """
            func main() {
                let n = 1
                f(n)
            }
            func f(_ n: &Int) {
                _ = consume n
            }
            """
        #expect(try errors(in: source) == [
            "6:9: error[E0301]: can't move the borrowed parameter 'n'; write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: [
        ("p.hit", "can't move 'p.hit' out of the borrowed parameter 'p'"),
        ("p.hit.damage", "can't move 'p.hit.damage' out of the borrowed parameter 'p'"),
    ])
    func `a move of a field out of a borrowed parameter is reported with the field's name`(
        field: borrowing String,
        message: borrowing String,
    ) throws {
        let source = """
            func main() {
                let s = Shot(range: 1, hit: Hit(damage: 2))
                f(s)
            }
            func f(_ p: &Shot) {
                _ = consume \(field)
            }
            """
        #expect(try errors(in: source) == ["6:9: error[E0311]: \(message); write 'copy' before it to take a copy"])
    }

    @Test(arguments: [
        ("", "n", [String]()),
        (
            "mutable &", "mutable n",
            ["7:9: error[E0301]: can't move the borrowed parameter 'n'; write 'copy' before it to take a copy"],
        ),
    ])
    func `a move out of an owned parameter is allowed, and one out of a mutable parameter is reported`(
        reference: borrowing String,
        argument: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                var n = 1
                f(\(argument))
                show(n)
            }
            func f(_ n: \(reference)Int) {
                _ = consume n
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a read of a borrowed parameter, and a move out of a local it was copied into, are allowed`() throws {
        let source = """
            func main() {
                let n = 1
                let s = Shot(range: 2, hit: Hit(damage: 3))
                f(n, s)
            }
            func f(_ n: &Int, _ p: &Shot) {
                let v = n
                _ = consume v
                show(p.range)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a move out of a parameter in a block that no path reaches is reported too`() throws {
        let source = """
            func main() {
                let n = 1
                f(n)
            }
            func f(_ n: &Int) {
                return
                _ = consume n
            }
            """
        #expect(try errors(in: source) == [
            "7:9: error[E0301]: can't move the borrowed parameter 'n'; write 'copy' before it to take a copy",
        ])
    }

    @Test func `moves out of parameters are reported in source order, a terminator's among them`() throws {
        // The outer `if`'s `else` lowers to a block before the inner `if`'s, so the IR has the moves out of order.
        let source = """
            func main() {
                let n = 1
                let s = Shot(range: 2, hit: Hit(damage: 3))
                let t = f(n, s, true)
                show(t.range)
            }
            func f(_ n: &Int, _ p: &Shot, _ c: Bool) -> Shot {
                if c {
                    if c { return consume p }
                } else {
                    _ = consume n
                }
                return Shot(range: 1, hit: Hit(damage: 1))
            }
            """
        #expect(try errors(in: source) == [
            "9:23: error[E0301]: can't move the borrowed parameter 'p'; write 'copy' before it to take a copy",
            "11:13: error[E0301]: can't move the borrowed parameter 'n'; write 'copy' before it to take a copy",
        ])
    }

    // The source names an array up to its first element at an index a local holds, so a part inside that element
    // is named from it, and an element inside it isn't named.
    @Test(arguments: [
        ("a[1]", "an element out of 'a'"),
        ("a[i]", "an element out of 'a'"),
        ("a[0].damage", "'damage' out of an element of 'a'"),
        ("grid[0][1]", "an element out of 'grid[0]'"),
        ("grid[i][1]", "a part out of an element of 'grid'"),
    ])
    func `a move out of an array's element, or out of a part of one, is reported at the move with the part it takes`(
        place: borrowing String,
        part: borrowing String,
    ) throws {
        let source = """
            func main() {
                let a = [Hit(damage: 1), Hit(damage: 2)]
                let grid = [[1, 2], [3, 4]]
                let i: UInt = 1
                _ = consume \(place)
            }
            """
        #expect(try errors(in: source) == [
            "5:9: error[E0315]: can't move \(part); write 'copy' before it to take a copy",
        ])
    }

    @Test func `a read of an element, and a move of the whole array, are allowed`() throws {
        let source = """
            func main() {
                let a = [Hit(damage: 1), Hit(damage: 2)]
                show(a[0].damage)
                let b = consume a
                show(b[1].damage)
            }
            """
        #expect(try errors(in: source) == [])
    }

    // An error writes a place as the source does, which it can't past an index that a local holds.
    @Test(arguments: [
        ("w.shots[i]", "an element out of 'w.shots'"),
        ("w.shots[0].hit.damage", "'hit.damage' out of an element of 'w.shots'"),
        ("grid[0][i]", "an element out of 'grid[0]'"),
        ("grid[i][j]", "a part out of an element of 'grid'"),
        ("boxes[0].hits[i].damage", "'damage' out of an element of 'boxes[0].hits'"),
        ("boxes[i].hits[0]", "'hits[0]' out of an element of 'boxes'"),
        ("boxes[i].hits[0].damage", "'hits[0].damage' out of an element of 'boxes'"),
        ("boxes[i].hits[j].damage", "a part out of an element of 'boxes'"),
    ])
    func `a move out of an array inside another value names the innermost array that the source names`(
        place: borrowing String,
        part: borrowing String,
    ) throws {
        let source = """
            func main() {
                let w = Wave(shots: [Shot(range: 1, hit: Hit(damage: 2))])
                let grid = [[1, 2], [3, 4]]
                let boxes = [Box(hits: [Hit(damage: 3)]), Box(hits: [Hit(damage: 4)])]
                let i: UInt = 0
                let j: UInt = 0
                _ = consume \(place)
            }
            struct Wave(var shots: [1 of Shot])
            struct Box(var hits: [1 of Hit])
            """
        #expect(try errors(in: source) == [
            "7:9: error[E0315]: can't move \(part); write 'copy' before it to take a copy",
        ])
    }

    @Test func `a move of an element out of a copy, which has no name, is reported as one out of an array`() throws {
        let source = """
            func main() {
                let a = [Hit(damage: 1), Hit(damage: 2)]
                let h = first(a)
                show(h)
            }
            func first(_ a: &[2 of Hit]) -> Hit { (copy a)[0] }
            """
        #expect(try errors(in: source) == [
            "6:39: error[E0315]: can't move an element out of an array; give the value it lies in a name first, "
                + "and copy it from there",
        ])
    }

    // The checks can't tell whether the memory at an address holds a value, so a move can't leave it holding none.
    @Test(arguments: [
        ("consume p.pointee", true),
        ("consume p.pointee.hit", true),
        ("consume p[0]", true),
        ("consume p[0].hit", true),
        ("copy p.pointee", false),
        ("copy p[0].hit", false),
    ])
    func `a move out of the place a pointer points to, or of a part of it, is reported, and a copy isn't`(
        value: borrowing String,
        isReported: consuming Bool,
    ) throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                unsafe {
                    let p = ptr(to: mutable s)
                    _ = \(value)
                }
            }
            """
        let expected = isReported
            ? [
                "5:13: error[E0319]: can't move a value out of the place a pointer points to; write 'copy' before it "
                    + "to take a copy",
            ]
            : []
        #expect(try errors(in: source) == expected)
    }
}
