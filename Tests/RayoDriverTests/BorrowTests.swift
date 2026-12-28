import Testing

struct BorrowTests {
    // The place changes once the `ref let`s that borrow it are last used, and a parameter's part is borrowed in place.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a 'ref let' borrows its place, so the place keeps its value, in debug and in release`(mode: [String]) {
        let source = """
            func main() {
                var e = Enemy(stats: Stats(hp: 5), slots: [6, 7])
                ref let hp = &e.stats.hp
                ref let slot = &e.slots[1]
                let c = true
                ref let either = if c { &e.slots[0] } else { &hp }
                print(hp + slot + either)
                e.stats.hp = 1
                print(e.stats.hp + e.slots[1])
                print(stats(of: &e))
            }
            func stats(of e: &Enemy) -> Int {
                ref let s = &e.stats
                return s.hp * 10
            }
            struct Enemy(var stats: Stats, var slots: [2 of Int])
            struct Stats(var hp: Int)
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "18\n8\n10\n", errors: ""))
    }

    // One branch borrows through another `ref let`, and the other borrows a place apart from it, so the paths join
    // holding different borrows.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a 'ref let' of an 'if' that borrows through another 'ref let' on one path runs`(mode: [String]) {
        let source = """
            func main() {
                var e = Enemy(stats: Stats(hp: 5))
                let c = false
                let four = 4
                ref let st = &e.stats
                ref let deep = if c { &st.hp } else { &four }
                ref let other = if !c { &st.hp } else { &four }
                print(deep + other)
                e.stats.hp = 2
                print(e.stats.hp)
            }
            struct Enemy(var stats: Stats)
            struct Stats(var hp: Int)
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "9\n2\n", errors: ""))
    }

    // Each array fills its own slot, and `last` could take over one that no longer lived. The calls recurse so that
    // they stay calls in release.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a 'ref let' of an 'if' reads the place of the branch that ran after later locals are made`(mode: [String]) {
        let source = """
            func main() {
                print(picked(true, 3))
                print(picked(false, 3))
            }
            func picked(_ first: Bool, _ depth: Int) -> Int {
                if depth > 5 { return picked(first, depth - 1) + 1 }
                let a = filled(1, depth)
                let b = filled(2, depth)
                ref let either = if first { &a } else { &b }
                let last = filled(100, depth)
                let sum = total(last, depth)
                return total(either, depth) * 1000 + sum
            }
            func filled(_ n: Int, _ depth: Int) -> Numbers {
                if depth > 0 {
                    let numbers = filled(n, depth - 1)
                    if numbers.all[0] == 77 { print(1) }
                    return consume numbers
                }
                return Numbers(all: .init(repeating: n))
            }
            func total(_ numbers: &Numbers, _ depth: Int) -> Int {
                if depth > 0 {
                    let sum = total(numbers, depth - 1)
                    if sum == 77 { print(2) }
                    return sum
                }
                return numbers.all[3] + numbers.all[7]
            }
            struct Numbers(let all: [64 of Int])
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "2200\n4200\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `the address of what an 'if' lends is that of the place of the branch that ran`(mode: [String]) {
        let source = """
            func main() {
                let c = true
                var a = 1
                var b = 2
                let p = unsafe ptr(to: if c { &a } else { &b })
                a = 5
                b = 6
                print(unsafe p.pointee)
                print(a + b)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n11\n", errors: ""))
    }

    // Each pair of lines runs one expression over a place written alone and over one that an `if` lends. A call reads
    // the place after its other arguments run, an element after its index does, and `+` reads its left side first.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a place that an 'if' lends is read when a place written alone is`(mode: [String]) {
        let source = """
            func main() {
                let c = true
                var a = enemy(1)
                let b = enemy(50)
                print(sum(&a.hit, raise(mutable a.hit), 3))
                print(sum(if c { &a.hit } else { &b.hit }, raise(mutable a.hit), 3))
                print(a.hits[UInt(raise(mutable a.hits[1])) % 2].damage)
                print((if c { a } else { b }).hits[UInt(raise(mutable a.hits[1])) % 2].damage)
                print(a.hit.damage + raise(mutable a.hit))
                print((if c { a } else { b }).hit.damage + raise(mutable a.hit))
            }
            func enemy(_ n: Int) -> Enemy {
                Enemy(hit: Hit(damage: n), hits: [Hit(damage: n + 1), Hit(damage: n + 3)])
            }
            func raise(_ h: mutable &Hit) -> Int {
                h.damage += 2
                return h.damage - 1
            }
            func sum(_ h: &Hit, _ n: Int, _ depth: Int) -> Int {
                if depth > 0 { return sum(h, n, depth - 1) }
                return h.damage * 100 + n
            }
            struct Enemy(var hit: Hit, var hits: [2 of Hit])
            struct Hit(var damage: Int)
            """
        let output = "302\n504\n6\n8\n11\n15\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    // Each value has a number of its own, and the calls recurse so that they stay calls in release. A temporary that a
    // branch fills is read after the paths meet, on each pass, and one branch chooses again.
    @Test(arguments: [["--debug"], ["--release"]])
    func `what an 'if' lends is read where it lies, in a place or in a temporary of its branch`(mode: [String]) {
        let source = """
            func main() {
                let a = squad(100)
                var i: UInt = 0
                while i < 4 {
                    let c = i % 2 == 0
                    let d = i < 2
                    print((if c {
                        (if d { a } else { squad(200) }).lead
                    } else {
                        squad(300).lead
                    }).hits[0].damage)
                    print((if c {
                        if d { a } else { squad(200) }
                    } else {
                        squad(300)
                    }).rest[i % 2].hits[0].damage)
                    print(read(if c { &a.lead.hit } else { &a.rest[i % 2].hits[0] }, 3))
                    for h in &squad(500).lead.hits { print(h.damage) }
                    i += 1
                }
            }
            func squad(_ n: Int) -> Squad { Squad(lead: enemy(n, 3), rest: [enemy(n + 10, 3), enemy(n + 20, 3)]) }
            func enemy(_ n: Int, _ depth: Int) -> Enemy {
                if depth > 0 { return enemy(n, depth - 1) }
                return Enemy(hit: Hit(damage: n), hits: [Hit(damage: n + 1), Hit(damage: n + 2)])
            }
            func read(_ h: &Hit, _ depth: Int) -> Int {
                if depth > 0 { return read(h, depth - 1) }
                return h.damage
            }
            struct Squad(var lead: Enemy, var rest: [2 of Enemy])
            struct Enemy(var hit: Hit, var hits: [2 of Hit])
            struct Hit(var damage: Int)
            """
        let passes = ["101\n111\n100", "301\n321\n121", "201\n211\n100", "301\n321\n121"].map { "\($0)\n501\n502\n" }
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: passes.joined(), errors: ""))
    }

    // The callee's frame is gone once `main` reads through the address, so only the caller's own place holds the 9.
    @Test(arguments: [["--debug"], ["--release"]], [
        """
        func hpAddress(_ s: mutable &S) -> *Int {
            ref let x = &s
            return unsafe ptr(to: x.hp)
        }
        """,
        """
        func hpAddress(_ s: mutable &S) -> *Int {
            when &s { .alive(hp) { return unsafe ptr(to: hp) } }
        }
        """,
    ])
    func `the address taken through a name that borrows a place is the place's own`(
        mode: [String],
        hpAddress: String,
    ) {
        // Each form of `S` holds the 7 that the later assignment replaces.
        let isEnum = hpAddress.contains("when")
        let source = """
            func main() {
                var s = \(isEnum ? "S.alive(7)" : "S(hp: 7)")
                let hp = hpAddress(mutable s)
                s = \(isEnum ? "S.alive(9)" : "S(hp: 9)")
                print(unsafe hp.pointee)
            }
            \(isEnum ? "enum S { case alive(Int) }" : "struct S(var hp: Int)")
            """
        #expect(run(source + "\n" + hpAddress, options: mode)
            == CommandResult(exitCode: 0, output: "9\n", errors: ""))
    }
}
