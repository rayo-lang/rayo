import Testing

struct UnusedValueCheckerTests {
    @Test func `an escaping address protects only later stores to the same local`() throws {
        // Take the address of x between writes to two locals.
        let source = """
            func main() {
                var x = 1
                var y = 2
                x = 3
                let p = unsafe ptr(to: mutable x)
                x = 4
                y = 5
                x = 6
                show(unsafe p.pointee)
            }
            """

        // Both initial assignments are overwritten. Only x can be read through p.
        let expected = [
            "2:9: error[E0308]: the value assigned to 'x' is never read",
            "3:9: error[E0308]: the value assigned to 'y' is never read",
            "7:5: error[E0308]: the value assigned to 'y' is never read",
        ]
        #expect(try errors(in: source) == expected)
    }

    @Test func `a value stored in a local that no code reads is reported at the store`() throws {
        let source = """
            func main() {
                let k = 1
            }
            """
        #expect(try errors(in: source) == ["2:9: error[E0308]: the value assigned to 'k' is never read"])
    }

    @Test
    func `a value that an assignment overwrites before any code reads it is reported, and the new one isn't`() throws {
        let source = """
            func main() {
                var x = 1
                x = 2
                show(x)
            }
            """
        #expect(try errors(in: source) == ["2:9: error[E0308]: the value assigned to 'x' is never read"])
    }

    @Test(arguments: ["unsafe ptr(to: mutable x)", "kept(mutable x)"])
    func `a value stored in a local lent to a call that may keep its address may be read through a pointer`(
        lending: borrowing String,
    ) throws {
        let source = """
            func main() {
                var x = 1
                let p = \(lending)
                x = 2
                show(unsafe p.pointee)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value stored after a call is reported unless the call's body may keep the local's address`() throws {
        // `stash` hands C the address of the local it is lent, and `look` only a pointer it is given.
        let source = """
            func main() {
                var x = 1
                stash(x)
                x = 2
                var y = 3
                look(y, unsafe ptr(to: x))
                y = 4
            }
            func stash(_ n: &Int) { unsafe keep(ptr(to: n)) }
            func look(_ n: &Int, _ p: *Int) { unsafe keep(p) }
            extern(c) func keep(_ p: *Int)
            """
        #expect(try errors(in: source) == ["7:5: error[E0308]: the value assigned to 'y' is never read"])
    }

    @Test func `a value stored after a call is reported where only the 'deinit' of another argument keeps an address`()
        throws {
        let source = """
            struct Pin(let id: Int) { deinit { _ = unsafe ptr(to: id) } }
            func set(_ n: mutable &Int, _ pin: Pin) { n = pin.id }
            func main() {
                var n = 0
                set(mutable n, Pin(id: 3))
                n = 4
            }
            """
        #expect(try errors(in: source) == ["6:5: error[E0308]: the value assigned to 'n' is never read"])
    }

    @Test func `a value stored in a matched local may be read through a pointer to its payload`() throws {
        let source = """
            enum Outer { case value(Int), none }
            func main() {
                var o = Outer.value(1)
                when mutable o {
                    .value(n) {
                        let p = unsafe ptr(to: mutable n)
                        o = Outer.value(2)
                        show(unsafe p.pointee)
                    }
                    .none {}
                }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value stored through a payload's name and overwritten before any read is reported`() throws {
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var e = Event.hit(0)
                change(mutable e)
                when &e { .hit(n) { show(n) } .none {} }
            }
            func change(_ e: mutable &Event) {
                when mutable e {
                    .hit(n) {
                        n = 1
                        if n > 0 { show(n) }
                        n = 2
                        n = 3
                    }
                    .none {}
                }
            }
            """
        #expect(try errors(in: source) == ["12:13: error[E0308]: the value assigned to 'n' is never read"])
    }

    // The enum keeps the value that the name's last store leaves, so code after the match may read it.
    @Test(arguments: [
        "n = 1",
        "show(n)\nn = 1",
        "while c { show(n)\nn = 1 }",
        "if c { n = 1\nreturn }\nn = 2",
        "while true { n = 1\nif c { break } }",
    ])
    func `the last value stored through a payload's name counts as read`(arm: borrowing String) throws {
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var e = Event.hit(0)
                let c = true
                _ = c
                when mutable e {
                    .hit(n) { \(arm) }
                    .none {}
                }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value stored through the name of a payload that lies at a pointer's address counts as read`() throws {
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var e = Event.hit(0)
                let p = unsafe ptr(to: mutable e)
                unsafe {
                    when mutable p.pointee {
                        .hit(n) {
                            n = 1
                            n = 2
                        }
                        .none {}
                    }
                }
            }
            """
        #expect(try errors(in: source) == [])
    }

    // No path from the match returns, so only the loop's own reads of the enum reach the stored value.
    @Test(arguments: [
        (arm: "n = 1", errors: []),
        (arm: "n = 1\nif c { while true { look(e) } }\nn = 2", errors: []),
        (arm: "n = 1\nn = 2", errors: ["8:19: error[E0308]: the value assigned to 'n' is never read"]),
    ])
    func `a value stored through a payload's name is read by a later loop that never ends and reads the enum`(
        arm: borrowing String,
        errors expected: borrowing [String],
    ) throws {
        let source = """
            enum Event { case hit(Int), none }
            func look(_ e: &Event) {}
            func main() {
                var e = Event.hit(0)
                let c = true
                _ = c
                when mutable e {
                    .hit(n) { \(arm) }
                    .none {}
                }
                while true { look(e) }
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    // The loop reads the payload of `outer` through its own name, `e`, and never `outer`.
    @Test(arguments: [
        "look(e)",
        "when &e { .hit(m) { show(m) } .none {} }",
    ], [
        (arm: "n = 1", errors: []),
        (arm: "n = 1\nif c { while true { look(e) } }\nn = 2", errors: []),
        (arm: "n = 1\nn = 2", errors: ["11:27: error[E0308]: the value assigned to 'n' is never read"]),
    ])
    func `a value stored through a nested payload's name is read through the name of the payload around it`(
        read: borrowing String,
        inner: consuming (arm: String, errors: [String]),
    ) throws {
        let source = """
            enum Event { case hit(Int), none }
            enum Outer { case event(Event), none }
            func look(_ e: &Event) {}
            func main() {
                var outer = Outer.event(Event.hit(0))
                let c = true
                _ = c
                when mutable outer {
                    .event(e) {
                        when mutable e {
                            .hit(n) { \(inner.arm) }
                            .none {}
                        }
                        while true { \(read) }
                    }
                    .none {}
                }
            }
            """
        #expect(try errors(in: source) == inner.errors)
    }

    // The function returns a part beside the one stored, and leaves the enum to its caller.
    @Test func `a value stored through a payload's name just before a return of another part counts as read`() throws {
        let source = """
            enum Event { case hit(Pair), none }
            struct Pair(var a: Int, var b: Int)
            func main() {
                var e = Event.hit(Pair(a: 1, b: 2))
                let left = change(mutable e)
                show(left)
                _ = consume e
            }
            func change(_ e: mutable &Event) -> Int {
                when mutable e {
                    .hit(p) {
                        p.a = 3
                        return p.b
                    }
                    .none { return 0 }
                }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: ["&e", "mutable e"])
    func `a payload's name that no code uses is reported, whether the match borrows to read or to change`(
        subject: borrowing String,
    ) throws {
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var e = Event.hit(0)
                when \(subject) {
                    .hit(n) {}
                    .none {}
                }
                e = .none
                _ = consume e
            }
            """
        #expect(try errors(in: source) == ["5:14: error[E0308]: the value assigned to 'n' is never read"])
    }

    @Test func `a value stored through a payload's name is read where a loop matches the enum again`() throws {
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var e = Event.hit(0)
                while true {
                    when mutable e {
                        .hit(n) { n = 1 }
                        .none {}
                    }
                }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value that a later argument stores through a payload's name is read where a branch lends the name`()
        throws {
        let source = """
            enum Event { case hit(Hit), none }
            func main() {
                let c = true
                var e = Event.hit(Hit(damage: 1))
                let other = Hit(damage: 2)
                when mutable e {
                    .hit(h) {
                        lend(if c { h } else { other }, unsafe {
                            h = Hit(damage: 3)
                            1
                        })
                        h = Hit(damage: 4)
                    }
                    .none {}
                }
                _ = consume e
            }
            func lend(_ h: &Hit, _ n: Int) {
                show(h)
                show(n)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value stored in either place a 'ref let' may name may be read through a pointer to it`() throws {
        let source = """
            func main() {
                let c = true
                var a = 1
                var b = 2
                ref let r = if c { &a } else { &b }
                let p = unsafe ptr(to: r)
                a = 3
                b = 4
                show(unsafe p.pointee)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        "if c { &x } else { &y }",
        "when &d { .north { &x } .south { &y } .east, .west { &x } }",
        "when &d { .north { &x } .south { if c { &x } else { &y } } .east { &y } .west { &x } }",
    ])
    func `a 'ref let' that no code reads is reported once, however many branches give it a place`(
        value: borrowing String,
    ) throws {
        let source = """
            enum Direction { case north, south, east, west }
            func f(_ c: &Bool, _ d: &Direction) {
                let x = 1
                let y = 2
                ref let r = \(value)
            }
            func main() {
                let c = true
                let d = Direction.north
                f(c, d)
            }
            """
        #expect(try errors(in: source) == ["5:13: error[E0308]: the value assigned to 'r' is never read"])
    }

    @Test func `a 'ref let' that branches give a place is read where only one path after them reads it`() throws {
        let source = """
            func main() {
                let c = true
                let x = 1
                let y = 2
                ref let r = if c { &x } else { &y }
                if c { show(r) }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `each of two 'ref let's that no code reads is reported`() throws {
        let source = """
            func main() {
                let c = true
                let x = 1
                let y = 2
                ref let r = if c { &x } else { &y }
                ref let s = if c { &x } else { &y }
            }
            """
        #expect(try errors(in: source) == [
            "5:13: error[E0308]: the value assigned to 'r' is never read",
            "6:13: error[E0308]: the value assigned to 's' is never read",
        ])
    }

    @Test func `a name that two patterns of an arm give is reported at each where no code reads it`() throws {
        let source = """
            enum Event { case hit(Int), missed(Int), none }
            func main() {
                let e = Event.hit(1)
                when &e {
                    .hit(n), .missed(n) {}
                    .none {}
                }
            }
            """
        #expect(try errors(in: source) == [
            "5:14: error[E0308]: the value assigned to 'n' is never read",
            "5:26: error[E0308]: the value assigned to 'n' is never read",
        ])
    }

    @Test(arguments: [
        // The call finds the function, so only another use reads the value.
        (arm: "where lit > 0 { _ = lit() }", isRead: true),
        (arm: "where lit() { show(lit) }", isRead: true),
        (arm: "where lit() && lit > 0 {}", isRead: true),
        (arm: "where lit > 0 { if lit() { show(lit) } }", isRead: true),
        // A call that passes the value uses it.
        (arm: "where lit() { _ = lit(lit) }", isRead: true),
        // No other use is left.
        (arm: "{ _ = lit() }", isRead: false),
        (arm: "where lit() {}", isRead: false),
        (arm: "where lit() { _ = lit() }", isRead: false),
    ])
    func `a call of the function whose name a pattern binds doesn't read the bound value`(
        arm: borrowing String,
        isRead: Bool,
    ) throws {
        let source = """
            enum Event { case hit(Int), none }
            func lit() -> Bool { true }
            func lit(_ n: Int) -> Int { n }
            func main() {
                let e = Event.hit(1)
                when &e {
                    .hit(lit) \(arm)
                    else {}
                }
            }
            """
        let unread = "7:14: error[E0308]: the value assigned to 'lit' is never read"
        let expected = isRead ? [] : [unread]
        #expect(try errors(in: source) == expected)
    }

    @Test(arguments: [
        // The cast finds the type, so only another use reads the value.
        (arm: "where Bits > 0 { show(unsafe p.cast(to: Bits.self).pointee.value) }", isRead: true),
        (arm: "where unsafe p.cast(to: Bits.self).pointee.value > 0 { show(Bits) }", isRead: true),
        (arm: "where Bits > 0 { let m = unsafe p.cast(to: Bits.self).pointee.value + Bits\nshow(m) }", isRead: true),
        // No other use is left.
        (arm: "{ show(unsafe p.cast(to: Bits.self).pointee.value) }", isRead: false),
        (arm: "where unsafe p.cast(to: Bits.self).pointee.value > 0 {}", isRead: false),
    ])
    func `a cast to the type whose name a pattern binds doesn't read the bound value`(
        arm: borrowing String,
        isRead: Bool,
    ) throws {
        let source = """
            struct Bits(let value: Int)
            enum Event { case hit(Int), none }
            func main() {
                let n = 2
                let p = unsafe ptr(to: n)
                let e = Event.hit(1)
                when &e {
                    .hit(Bits) \(arm)
                    else {}
                }
            }
            """
        let unread = "8:14: error[E0308]: the value assigned to 'Bits' is never read"
        let expected = isRead ? [] : [unread]
        #expect(try errors(in: source) == expected)
    }

    @Test func `a value beside the part a 'ref let' names may be read through a pointer to that part`() throws {
        let source = """
            func main() {
                var a = [1, 2]
                a[1] = 3
                ref let first = &a[0]
                let p = unsafe ptr(to: first)
                show(unsafe p.advanced(by: 1).pointee)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a store is skipped only where some path to it has lent its local to a call that may keep the address`()
        throws {
        // The last store comes after the path that lends `x`, and the store in the `else` doesn't.
        let source = """
            func main() {
                let c = true
                var x = 1
                x = 2
                if c {
                    let p = unsafe ptr(to: mutable x)
                    show(unsafe p.pointee)
                } else {
                    x = 3
                }
                x = 4
            }
            """
        #expect(try errors(in: source) == [
            "3:9: error[E0308]: the value assigned to 'x' is never read",
            "9:9: error[E0308]: the value assigned to 'x' is never read",
        ])
    }

    @Test func `a value read on one of the paths from its store is used, though another path overwrites it`() throws {
        let source = """
            func main() {
                let c = true
                var x = 1
                if c { show(x) }
                x = 2
                _ = consume x
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("x + 1", [String]()),
        (
            "1",
            [
                "3:9: error[E0308]: the value assigned to 'x' is never read",
                "5:9: error[E0308]: the value assigned to 'x' is never read",
            ],
        ),
    ])
    func `a value stored in a loop's body is used when the next pass reads it`(
        value: borrowing String,
        expected: borrowing [String],
    ) throws {
        let source = """
            func main() {
                var n = 0
                var x = 0
                while n < 3 {
                    x = \(value)
                    n += 1
                }
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a branch's condition and a return's result read the locals they name`() throws {
        let source = """
            func main() {
                let r = f()
                show(r)
            }
            func f() -> Int {
                let b = true
                if b { return 1 }
                let x = 2
                return consume x
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a block that no path reaches reports nothing`() throws {
        let source = """
            func main() {
                return
                let k = 1
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("show(s)", [String]()),
        ("show(s.hit)", []),
        ("show(s.hit.damage)", []),
        ("show(s.range)", ["3:5: error[E0308]: the value assigned to 's.hit.damage' is never read"]),
    ])
    func `a value stored in a field is read by a later read of the field, or of a struct that holds it`(
        later: borrowing String,
        expected: borrowing [String],
    ) throws {
        // The last read, of `range`, reads the Shot that `s` is given, so only the store to `damage` may go unread.
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                s.hit.damage = 9
                \(later)
                show(s.range)
            }
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a store to a field leaves the struct's other fields as they were, which a later read still reads`()
        throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                s.range = 9
                show(s.hit.damage)
                show(s.range)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("s.range = 9", "s.range"),
        ("s.hit.damage = 9", "s.hit.damage"),
        ("s.hit = Hit(damage: 9)", "s.hit"),
    ])
    func `a later read of the whole struct doesn't read a field's value that a store replaced before it`(
        assignment: borrowing String,
        field: borrowing String,
    ) throws {
        // The struct's other fields keep the values the first store to `s` gave them, which the move reads.
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                \(assignment)
                \(assignment)
                _ = consume s
            }
            """
        #expect(try errors(in: source) == ["3:5: error[E0308]: the value assigned to '\(field)' is never read"])
    }

    @Test func `a struct's value is never read when each of its fields that code reads is replaced first`() throws {
        let source = """
            func main() {
                var s = Shot(range: 1, hit: Hit(damage: 2))
                s.range = 9
                show(s.range)
            }
            """
        #expect(try errors(in: source) == ["2:9: error[E0308]: the value assigned to 's' is never read"])
    }

    @Test(arguments: [
        // A read of the other element reads what the array was first given there, but not the store.
        ("show(a[1].damage)", "3:5: error[E0308]: the value assigned to 'a[0]' is never read"),
        // A store to the same element replaces the first store's value before any code reads it.
        ("a[0] = Hit(damage: 4)\n    _ = consume a", "3:5: error[E0308]: the value assigned to 'a[0]' is never read"),
        // A store to each element replaces the whole of what the array was first given.
        ("a[1] = Hit(damage: 4)\n    _ = consume a", "2:9: error[E0308]: the value assigned to 'a' is never read"),
    ])
    func `a value stored in an element is read by a later read of the element, or of the array`(
        later: borrowing String,
        error: borrowing String,
    ) throws {
        let source = """
            func main() {
                var a = [Hit(damage: 7), Hit(damage: 7)]
                a[0] = Hit(damage: 9)
                \(later)
            }
            """
        #expect(try errors(in: source) == [copy error])
    }

    @Test func `a value stored in an element, and one a compound assignment stores in a part of it, are read later`()
        throws {
        let source = """
            func main() {
                var a = [Hit(damage: 7), Hit(damage: 7)]
                a[0] = Hit(damage: 9)
                a[0].damage += 1
                show(a[0].damage)
                show(a[1].damage)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a compound assignment reads the value it replaces, and stores one that code must read`() throws {
        let source = """
            func main() {
                var x = 1
                show(x)
                x += 1
            }
            """
        #expect(try errors(in: source) == ["4:5: error[E0308]: the value assigned to 'x' is never read"])
    }

    @Test(arguments: [
        // Each store is read by the borrow of the whole array after it, through the call. `i` holds an index that
        // may be any element's, so a store through it may reach any of them.
        (
            """
            let i: UInt = 5
                a[0] = Empty()
                _ = total(a)
                a[i] = Empty()
                _ = total(a)
                a[0] = Empty()
                _ = total(a)
            """,
            [String](),
        ),
        // A later store to the same element replaces the first one's value before the borrow reads it.
        (
            "a[0] = Empty()\n    a[0] = Empty()\n    _ = total(a)",
            ["3:5: error[E0308]: the value assigned to 'a[0]' is never read"],
        ),
    ])
    func `an element of an array is stored to and borrowed without a visit to each of its other elements`(
        statements: borrowing String,
        expected: borrowing [String],
    ) throws {
        // A check that visited each element would never end.
        let source = """
            func main() {
                var a: [9223372036854775807 of Empty] = .init(repeating: Empty())
                \(statements)
            }
            func total(_ a: &[9223372036854775807 of Empty]) -> Int { 0 }
            struct Empty
            """
        #expect(try errors(in: source) == copy expected)
    }

    @Test func `a value stored in an element is read by a branch, though a later store replaces it there`() throws {
        // The last call reads the array but for the element stored just before it, and the 'if' reads the element too.
        let source = """
            func main() {
                let c = true
                var a = Box(items: [1, 2])
                let b = [3, 4]
                a.items[0] = 7
                _ = total(if c { &a.items } else { &b })
                a.items[0] = 9
                _ = total(a.items) + total(b)
            }
            func total(_ items: &[2 of Int]) -> Int { items[0] + items[1] }
            struct Box(var items: [2 of Int])
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `stores to a different element on each of many paths are checked without following each path`() throws {
        // The paths store to 2^64 different sets of elements, and the borrow reads each of them. A check that followed
        // each path would never end.
        #expect(try errors(in: conditionalStores(64)) == [])
    }

    @Test func `a store to an element at an index the source writes is read through an index that a local holds`()
        throws {
        let source = """
            func main() { f(1) }
            func f(_ i: UInt) {
                var a = [1, 2]
                show(a[0])
                a[0] = 5
                show(a[i])
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a store to an element at an index a local holds leaves a later read through that local reading`()
        throws {
        // `i` holds a new index by the time the read goes through it, so the read may reach an element the store
        // left as the first store to `a` made it.
        let source = """
            func main() {
                var a = [Hit(damage: 7), Hit(damage: 7)]
                var i: UInt = 0
                a[i] = Hit(damage: 9)
                i = 1
                show(a[i].damage)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a value assigned to a mutable parameter is read at every return, since its caller reads it`() throws {
        let source = """
            func main() {
                var n = 1
                f(mutable n)
                show(n)
            }
            func f(_ n: mutable &Int) {
                let c = true
                if c {
                    n = 1
                    return
                }
                n = 2
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `an owned parameter that code reads is not reported`() throws {
        let source = """
            func main() {
                f(1)
            }
            func f(_ n: Int) {
                show(n)
            }
            """
        #expect(try errors(in: source) == [])
    }

    // `_ =` drops a copy of an implicitly copyable value bare, and `consume` moves any other value out and destroys it.
    @Test(arguments: [
        ("Int", "1", "'_ = n'"),
        ("Bool", "true", "'_ = n'"),
        ("[2 of Int]", "[1, 2]", "'consume n'"),
        ("Hit", "Hit(damage: 1)", "'consume n'"),
    ])
    func `an owned parameter that no code reads is a warning where it is declared, with the drop that fits its type`(
        type: borrowing String,
        argument: borrowing String,
        drop: borrowing String,
    ) throws {
        let source = """
            func main() {
                f(\(argument))
            }
            func f(_ n: \(type)) {}
            """
        #expect(try errors(in: source) == [
            "4:10: warning[E0318]: the parameter 'n' is never read; write \(drop) to drop it",
        ])

        // The module is as good as one with nothing unread, so the stage hands it on.
        _ = try checked(source)
    }

    @Test func `a value assigned to an owned parameter in the body, which no code reads, is an error`() throws {
        // The first function reads its argument before it assigns over it, and the second never does.
        let source = """
            func main() {
                f(1)
                g(1)
            }
            func f(_ n: Int) {
                show(n)
                n = 2
            }
            func g(_ n: Int) {
                n = 2
            }
            """
        #expect(try errors(in: source) == [
            "7:5: error[E0308]: the value assigned to 'n' is never read",
            "9:10: warning[E0318]: the parameter 'n' is never read; write '_ = n' to drop it",
            "10:5: error[E0308]: the value assigned to 'n' is never read",
        ])
    }

    @Test func `a borrowed parameter that no code reads is not reported`() throws {
        let source = """
            func main() {
                let n = 1
                f(n)
            }
            func f(_ n: &Int) {}
            """
        #expect(try errors(in: source) == [])
    }

    // The checks can't tell which path a run takes, so a read on any path uses the parameter.
    @Test(arguments: [
        "if c { show(s) }",
        "if c { _ = consume s }",
        "while c {\n        _ = consume s.hit\n        return\n    }",
    ])
    func `an owned parameter that one path reads, or moves in part, is used`(statement: borrowing String) throws {
        let source = """
            func main() {
                f(Shot(range: 1, hit: Hit(damage: 2)), true)
            }
            func f(_ s: Shot, _ c: Bool) {
                \(statement)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [("Int", "1", "n"), ("Int", "1", "consume n"), ("Hit", "Hit(damage: 1)", "consume n")])
    func `an owned parameter that '_ =' drops is used`(
        type: borrowing String,
        argument: borrowing String,
        dropped: borrowing String,
    ) throws {
        let source = """
            func main() {
                f(\(argument))
            }
            func f(_ n: \(type)) {
                _ = \(dropped)
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [("Hit(damage: 1)", "n.damage"), ("[4, 5]", "n[0]")])
    func `a local that '_ = copy' drops a copy of keeps its value`(
        value: borrowing String,
        read: borrowing String,
    ) throws {
        let source = """
            func main() {
                let n = \(value)
                _ = copy n
                show(\(read))
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a pointer taken on one pass of a loop doesn't reach a value stored in the next pass's local`() throws {
        // A declaration starts the local's life again, which no pointer to its last life reaches.
        let source = """
            func main() {
                var c = true
                while c {
                    var x = 1
                    x = 2
                    let p = unsafe ptr(to: x)
                    c = unsafe p.pointee == 1
                }
            }
            """
        #expect(try errors(in: source) == ["4:13: error[E0308]: the value assigned to 'x' is never read"])
    }

    @Test(arguments: ["ptr(to: a[0])", "ptr(to: mutable a[0])"])
    func `a value stored in one element may be read through a pointer to another`(address: borrowing String) throws {
        // `advanced(by:)` leads from one element to the others.
        let source = """
            func main() {
                var a = [1, 2]
                a[1] = 3
                let p = unsafe \(address)
                show(unsafe p.advanced(by: 1).pointee)
            }
            """
        #expect(try errors(in: source) == [])
    }
}

/// A `main` that stores to element `i` of an array of 64 Ints on the path through the `i`th of `branches` `if`s, then
/// borrows the whole array.
private func conditionalStores(_ branches: borrowing Int) -> String {
    let stores = (0..<branches).map { "    if c { a[\($0)] = 0 }" }
    return """
        func main() {
            let c = true
            var a: [64 of Int] = .init(repeating: 0)
        \(stores.joined(separator: "\n"))
            use(a)
        }
        func use(_ a: &[64 of Int]) {}
        """
}
