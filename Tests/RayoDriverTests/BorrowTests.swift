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
