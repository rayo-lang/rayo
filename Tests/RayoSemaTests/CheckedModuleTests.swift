import RayoCheckedModule
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import SnapshotTesting
import Testing

/// Parses `source` and checks it where it sees `prelude` in place of std's, and expects the checked program's text to
/// be the snapshot `name.checked`.
private func expectChecking(
    of source: String,
    toMatch name: String,
    seeing prelude: ParsedFile = emptyPrelude,
    for target: Target = .host,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    let (file, syntaxErrors) = parseSource(source)
    try #require(syntaxErrors.isEmpty, "\(syntaxErrors)", sourceLocation: sourceLocation)
    let (program, checkErrors) = Checker.check(.init([file]), seeing: .init([prelude], named: .std), for: target)
    try #require(checkErrors.isEmpty, "\(checkErrors)", sourceLocation: sourceLocation)
    let executable = program.withoutUnreachedFunctions()
    Snapshot("\(name).checked").expect(CheckedPrinter.text(of: executable), sourceLocation: sourceLocation)
}

@Suite("The checked program of each construct")
struct CheckedModuleTests {
    @Test func `a function's parameters are its first locals, and a call names the function it resolves to`() throws {
        try expectChecking(of: """
            func main() {
                print(add(1, to: 2))
                print(isZero(0))
                greet()
            }
            func add(_ a: Int, to b: Int) -> Int { a + b }
            func isZero(_ n: Int) -> Bool {
                return n == 0
            }
            func greet() {
                return
            }
            """, toMatch: "functions", seeing: standInPrelude)
    }

    @Test func `a float literal has its float type and its value in the fewest digits that give it`() throws {
        let source = """
            func main() {
                let f: Float = 0.1
                let d = 1_000.250
                let sum: Float = add(-2, 1e3)
            }
            func add(_ a: Float, _ b: Float) -> Float { a }
            """
        try expectChecking(of: source, toMatch: "float-literals")
    }

    @Test func `a struct's static function is named after the struct, and calls reach it`() throws {
        try expectChecking(of: """
            func main() {
                print(Enemy.boss(hp: 300).hp)
            }
            struct Enemy(var hp: Int) {
                static func grunt() -> Self { Self(hp: 10) }
                static func boss(hp: Int) -> Enemy {
                    let made = grunt()
                    _ = consume made
                    return Enemy(hp: copy hp)
                }
            }
            """, toMatch: "static-functions", seeing: standInPrelude)
    }

    @Test func `a function whose parameters the source writes with C aliases is named by the types they name`() throws {
        try expectChecking(of: """
            func main() {
                let x: Int32 = 1
                print(Int(f(3, unsafe ptr(to: x))))
            }
            func f(_ n: CInt, _ p: *CInt) -> CInt { n }
            """, toMatch: "c-aliases", seeing: standInPrelude)
    }

    @Test func `a C function is declared with no body, and a call reaches it as it reaches any function`() throws {
        try expectChecking(of: """
            extern(c) func abs(_ x: CInt) -> CInt
            extern(c) func srand(seed: CUInt)
            func main() {
                unsafe srand(seed: 1)
                print(Int(unsafe abs(-7)))
            }
            """, toMatch: "c-functions", seeing: standInPrelude)
    }

    @Test func `a function the file declares takes the calls of the prelude function of its parameters`() throws {
        // `print(1)` reaches the file's own `print`, and `print(true)` the prelude's, which the file leaves free.
        try expectChecking(of: """
            func main() {
                print(1)
                print(true)
            }
            func print(_ x: Int) {}
            """, toMatch: "shadowed-prelude-function", seeing: standInPrelude)
    }

    @Test func `a number given to 'print' goes to the one of its default type, and an Int place is copied`() throws {
        try expectChecking(of: """
            func main() {
                print(1)
                print(-1)
                print(1 + 2)
                print(f())
                let x = 5
                print(x)
            }
            func f() -> Int { 4 }
            """, toMatch: "prints", seeing: standInPrelude)
    }

    @Test func `a call resolves to the function of its name whose labels and types its arguments fit`() throws {
        try expectChecking(of: """
            func main() {
                print(kind(5))
                print(kind(true))
                print(kind(of: 5))
                print(kind())
            }
            func kind(_ x: Int) { 1 }
            func kind(_ b: Bool) -> Int { 2 }
            func kind(of x: Int) -> Int { 3 }
            func kind() -> Int { 4 }
            """, toMatch: "overloads", seeing: standInPrelude)
    }

    @Test func `a call reaches the functions of its name past a local, a parameter or a struct of that name`() throws {
        // Every use of a shared name other than a call or a type annotation refers to the local or the parameter.
        try expectChecking(of: """
            func main() {
                var print: Int
                print = 3
                print(print)
                let main = copy print
                print(next(main))
                print(sum(3))
                show(print: 7)
                let S = 2
                var s: S
                print(S)
            }
            func next(_ next: Int) -> Int { copy next + 1 }
            func sum(_ sum: Int) -> Int {
                if sum == 0 { return 0 }
                return sum + sum(sum - 1)
            }
            func show(print: Int) { print(print) }
            struct S(var a: Int)
            """, toMatch: "shared-names", seeing: standInPrelude)
    }

    @Test func `each operator on Ints and Bools has the type of its value`() throws {
        try expectChecking(of: """
            func main() {
                let a = 7
                let b = 2
                print(a + b * a - b / a % b)
                print(-a)
                print(a == b && a != b || a < b)
                print(a <= b || a > b && a >= b)
                let t = true
                print(!t)
            }
            """, toMatch: "operators", seeing: standInPrelude)
    }

    @Test func `a local is a 'let' or a 'var', and an assignment names the place it stores in`() throws {
        try expectChecking(of: """
            func main() {
                let x = 1
                var y: Int
                y = copy x
                y += 2
                y -= 1
                y *= 3
                print(y)
            }
            """, toMatch: "locals", seeing: standInPrelude)
    }

    @Test func `an 'if' is a statement or a value, and a loop's 'break' and 'continue' are statements`() throws {
        try expectChecking(of: """
            func main() {
                var i = 0
                let c = true
                if c { print(1) } else { print(2) }
                let y = if c { 1 } else { 2 }
                while i < y {
                    i += 1
                    if i == 1 { continue }
                    break
                }
            }
            """, toMatch: "control-flow", seeing: standInPrelude)
    }

    @Test func `a match holds its subject, and each arm's patterns, the names they declare, guard and body`() throws {
        try expectChecking(
            of: """
                enum E { case a(Int), b(Int), c(Bool, Int), d }
                func main() {
                    let e = E.a(1)
                    print(when &e {
                        .a(n), .b(n) where n > 1 { copy n }
                        .b(2), .c(true, _) { 2 }
                        else { 3 }
                    })
                }
                """,
            toMatch: "matches",
            seeing: standInPrelude,
        )
    }

    @Test func `only a loop whose condition is 'true' says that its condition always holds`() throws {
        try expectChecking(of: """
            func main() {
                while true { break }
                while false {}
            }
            """, toMatch: "always-holding-loops")
    }

    @Test func `a 'mutable' argument passes its place for change, to the overload that borrows for change`() throws {
        try expectChecking(of: """
            func main() {
                var e = Enemy(hp: 1)
                heal(mutable e)
                heal(e)
                bump(mutable e.hp)
            }
            func heal(_ e: mutable &Enemy) { bump(mutable e.hp) }
            func heal(_ e: &Enemy) { print(e.hp) }
            func bump(_ n: mutable &Int) { n += 1 }
            struct Enemy(var hp: Int)
            """, toMatch: "mutable-arguments", seeing: standInPrelude)
    }

    @Test func `checking leaves a local written bare as its value, and a 'copy' of it as a copy`() throws {
        try expectChecking(of: """
            func main() {
                let a = 1
                let b = copy a
                ref let c = &a
                print(b + c)
            }
            """, toMatch: "places", seeing: standInPrelude)
    }

    @Test func `a struct is made by its primary initializer, and a field is a place in a local or temporary`() throws {
        try expectChecking(of: """
            struct Shot(let range: Int, var hit: Hit)
            struct Hit(var damage: Int)
            func main() {
                let damage = 7
                var s = Shot(range: 4, hit: Hit(damage: damage))
                s.hit.damage = 9
                print(s.range)
                ref let h = &s.hit
                print(h.damage)
                print(Hit(damage: 3).damage)
            }
            """, toMatch: "structs", seeing: standInPrelude)
    }

    @Test func `an element is a place that names its array's count, and holds its index, a literal as a UInt`() throws {
        try expectChecking(of: """
            struct Hit(var damage: Int)
            func main() {
                let hits = [[Hit(damage: 1)], [Hit(damage: 2)]]
                let i: UInt = 1
                print(hits[i][0].damage)
                let h = copy hits[0][i - 1]
                print(h.damage)
            }
            """, toMatch: "elements", seeing: standInPrelude)
    }

    @Test func `a count holds the place of the array it counts, and roots a place that goes on from it`() throws {
        try expectChecking(of: """
            func main() {
                let grid = [[1, 2, 3], [4, 5, 6]]
                let i: UInt = 1
                print(grid.count)
                print(grid[i].count)
                let n = copy grid.count
                print(n)
            }
            """, toMatch: "counts", seeing: standInPrelude)
    }

    @Test func `a 'static if' holds the taken branch's statements, beside the locals that the others read`() throws {
        // No target meets the condition, so the snapshot is the same on every host.
        let source = """
            func main() {
                let x = 1
                static if target.platform == .macOS && target.platform == .linux {
                    print(x)
                } else {
                    let y = 2
                    print(y)
                }
                print(3)
            }
            """
        try expectChecking(of: source, toMatch: "static-if", seeing: standInPrelude)
    }

    @Test func `a 'static if' marks each exit of its untaken branches, with what it overwrites`() throws {
        // No target meets the condition, so the snapshot is the same on every host.
        let source = """
            struct Pair(var a: Int, var b: Int)
            func main() {
                var pair = Pair(a: 1, b: 2)
                while true {
                    static if target.platform == .macOS && target.platform == .linux {
                        if true { break }
                        pair.b = 4
                        return
                    }
                }
            }
            """
        try expectChecking(of: source, toMatch: "static-if-exits")
    }

    // Linux takes the first branch in place of the target's, and Windows takes none.
    @Test func `a 'static if' holds the steps that each other platform's run takes`() throws {
        let source = """
            struct Pair(var a: Int, var b: [2 of Int])
            func main() {
                var pair = Pair(a: 1, b: [2, 3])
                let i: UInt = 1
                while true {
                    static if target.platform == .linux {
                        if pair.a == 1 { break }
                        while pair.a == 2 { pair.b[i] = 5 }
                        pair.b[1] = 4
                        return
                    } else static if target.platform == .macOS {
                        pair.a = 6
                    }
                }
            }
            """
        let target = Target(platform: .macOS, architecture: .arm64)
        try expectChecking(of: source, toMatch: "static-if-steps", for: target)
    }

    @Test func `an 'unsafe' block that is a statement is a scope, which ends before the statements after it`() throws {
        let source = """
            func main() {
                unsafe {
                    let a = 1
                    unsafe {
                        let b = 2
                        print(b)
                    }
                    print(a)
                }
                while true {
                    unsafe { break }
                }
            }
            """
        try expectChecking(of: source, toMatch: "unsafe-blocks", seeing: standInPrelude)
    }

    @Test func `a loop over a range holds its bounds, its name, its condition and its body`() throws {
        let source = """
            func main() {
                let n: Int8 = 3
                for i in 0..<n where i > 1 { print(Int(i)) }
                for _ in 1...2 {}
            }
            """
        try expectChecking(of: source, toMatch: "range-loops", seeing: standInPrelude)
    }

    @Test func `a type that lists '~Copyable' says so, and one that only holds such a type doesn't`() throws {
        let source = """
            struct Ticket(let seat: Int): ~Copyable
            enum Seal: ~Copyable { case whole, broken }
            struct Hand(var ticket: Ticket, var seal: Seal)
            func main() { _ = Hand(ticket: Ticket(seat: 1), seal: .whole) }
            """
        try expectChecking(of: source, toMatch: "move-only-types")
    }

    @Test func `a loop over an array holds the array in a local of its own, which its mark says how to take`() throws {
        let source = """
            func main() {
                var a = [1, 2]
                for n in mutable a { n += 1 }
                for n in &a where n > 2 { print(n) }
                for n in consume a { print(n) }
                for _ in [3, 4] {}
            }
            """
        try expectChecking(of: source, toMatch: "array-loops", seeing: standInPrelude)
    }
}
