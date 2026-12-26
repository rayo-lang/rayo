import Testing

struct EvaluationOrderTests {
    // Each operand that reads `x` comes before one that changes it, which must not change the value already read.
    // Each case prints what it read, then `x` as the later operand left it.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an operand's value is read before a later operand changes its place`(mode: [String]) {
        let source = """
            func main() {
                let c = true
                var x = 1
                print(x + unsafe {
                    x = 5
                    1
                })
                print(x)
                x = 1
                print(x + if c {
                    x = 5
                    1
                } else { 1 })
                print(x)
                x = 1
                print(x + bump(mutable x))
                print(x)
                x = 1
                print(add(x, unsafe {
                    x = 5
                    1
                }))
                print(x)
                x = 1
                let pair = [x, bump(mutable x)]
                print(pair[0])
                print(x)
            }
            func bump(_ x: mutable &Int) -> Int {
                x += 1
                return 0
            }
            func add(_ a: Int, _ b: Int) -> Int { a + b }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0,
            output: "2\n5\n2\n5\n1\n2\n2\n5\n1\n2\n",
            errors: "",
        ))
    }

    // A call may change a place through a pointer it is given, inside a value or on its own, so each operand that
    // reads `x` comes before it. Each case prints what it read, then `x` as the call left it.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an operand's value is read before a later call changes its place through a pointer`(mode: [String]) {
        let source = """
            struct Holder(var p: *Int)
            func set(_ p: *Int) -> Int {
                unsafe {
                    p.pointee = 5
                }
                return 1
            }
            func setHeld(_ h: &Holder) -> Int {
                set(h.p)
            }
            func setAll(_ a: [1 of Holder]) -> Int {
                setHeld(a[0])
            }
            func main() {
                var x = 1
                let p = unsafe ptr(to: mutable x)
                print(x + set(p))
                print(x)
                x = 1
                print(unsafe p.pointee + set(p))
                print(x)
                x = 1
                let h = Holder(p: p)
                print(x + setHeld(h))
                print(x)
                x = 1
                print(x + setAll([Holder(p: p)]))
                print(x)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "2\n5\n2\n5\n2\n5\n2\n5\n", errors: "",
        ))
    }

    // Each value adds 10 to the place it is assigned to, and gives 1, so the place ends 11 above where it started.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a compound assignment reads its place after its value has changed it`(mode: [String]) {
        let source = """
            struct Counter(var n: Int) {
                mutating func next() -> Int {
                    n += 10
                    return 1
                }
                mutating func advance() { n += next() }
            }
            func next(_ n: mutable &Int) -> Int {
                n += 10
                return 1
            }
            func nextThrough(_ p: *Int) -> Int {
                unsafe { next(mutable p.pointee) }
            }
            func main() {
                var n = 1
                n += next(mutable n)
                print(n)
                n += unsafe {
                    n += 10
                    1
                }
                print(n)
                var counter = Counter(n: 1)
                counter.n += counter.next()
                print(counter.n)
                counter.advance()
                print(counter.n)
                var counts = [1, 2]
                for count in mutable counts { count += next(mutable count) }
                print(counts[0])
                print(counts[1])
                var pointed = 1
                let p = unsafe ptr(to: mutable pointed)
                unsafe { p.pointee += nextThrough(p) }
                print(pointed)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0,
            output: "12\n23\n12\n23\n12\n13\n12\n",
            errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a compound assignment to an element finds it before its value changes the index`(mode: [String]) {
        let source = """
            func main() {
                var counts = [1, 2]
                var i: UInt = 0
                counts[i] += moveOn(mutable i, mutable counts)
                print(counts[0])
                print(counts[1])
                print(i)
            }
            func moveOn(_ i: mutable &UInt, _ counts: mutable &[2 of Int]) -> Int {
                i += 1
                counts[0] = 10
                return 5
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "15\n2\n1\n", errors: ""))
    }
}
