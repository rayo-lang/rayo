import Testing

struct UnsafeTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `an 'unsafe' block runs its statements where it stands`(mode: [String]) {
        let source = "func main() {\nvar x = 1\nprint(x)\nunsafe {\nx = 5\nprint(x)\n}\nprint(x + 1)\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "1\n5\n6\n", errors: ""))
    }

    // The value comes from a parameter, so a release build can't fold the block away.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an 'unsafe' block used for its value gives the value of the expression it ends in`(mode: [String]) {
        let source = """
            func main() {
                show(20)
            }
            func show(_ x: Int) {
                let v = unsafe {
                    let a = x + 1
                    a * 2
                }
                let s: Int16 = unsafe { 7 }
                print(v)
                print(Int(s))
                print(unsafe x - 1)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "42\n7\n19\n", errors: ""))
    }

    // The block's value is lent to `show`, borrowed by a `ref let`, moved into `moved`, and left behind by a `return`.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an 'unsafe' block gives its position to the value it ends in`(mode: [String]) {
        let source = """
            struct Enemy(var hp: Int)
            func show(_ e: &Enemy) { print(e.hp) }
            func early(_ c: Bool) -> Int {
                let v = unsafe {
                    if c { return 7 }
                    3
                }
                return v
            }
            func main() {
                let a = 41
                ref let r = unsafe { &a }
                print(r + 1)
                let e = Enemy(hp: 5)
                show(unsafe { e })
                let moved = unsafe {
                    let t = Enemy(hp: 9)
                    consume t
                }
                show(moved)
                print(early(true))
                print(early(false))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "42\n5\n9\n7\n3\n", errors: ""))
    }

    // The subjects lie behind pointers that `f` is given, so a release build can't tell what the names refer to.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a loop and a match read and change the place that 'unsafe' lends them`(mode: [String]) {
        let source = """
            struct Enemy(var hp: Int)
            enum State { case idle, struck(Enemy) }
            func f(_ p: *[2 of Enemy], _ q: *State) {
                for e in unsafe mutable p.pointee { e.hp += 5 }
                for e in unsafe &p.pointee { print(e.hp) }
                when unsafe mutable q.pointee { .struck(e) { e.hp += 10 } .idle {} }
                when unsafe &q.pointee { .struck(e) { print(e.hp) } .idle {} }
            }
            func main() {
                var a = [Enemy(hp: 1), Enemy(hp: 2)]
                var s: State = .struck(Enemy(hp: 3))
                unsafe { f(ptr(to: mutable a), ptr(to: mutable s)) }
                for e in &a { print(e.hp) }
                when &s { .struck(e) { print(e.hp) } .idle {} }
            }
            """
        let output = "6\n7\n13\n6\n7\n13\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    // The place is one that outlives the block, or a temporary, which lives until the loop ends.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a block runs its statements once, before the loop or the match takes the place it lends`(mode: [String]) {
        let source = """
            struct Enemy(var hp: Int)
            enum State { case idle, struck(Enemy) }
            func makeEnemies(_ n: Int) -> [2 of Enemy] { [Enemy(hp: n), Enemy(hp: n + 1)] }
            func main() {
                var a = makeEnemies(1)
                for e in unsafe {
                    print(100)
                    mutable a
                } { e.hp += 1 }
                for e in unsafe {
                    a[0].hp += 5
                    &a
                } { print(e.hp) }
                for e in unsafe {
                    print(200)
                    &makeEnemies(20)
                } { print(e.hp) }
                let s: State = .struck(Enemy(hp: 3))
                when unsafe {
                    print(300)
                    &s
                } { .struck(e) { print(e.hp) } .idle {} }
            }
            """
        let output = "100\n7\n3\n200\n20\n21\n300\n3\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    @Test func `an 'unsafe' block used for its value fails to build without an expression at its end`() {
        let source = "func main() {\nvar x = 1\nlet v = unsafe {\nx = 5\n}\nprint(x)\n}"
        let error = "error[E0401]: an 'unsafe' block used for its value needs an expression at its end"
        #expect(run(source) == CommandResult(exitCode: 1, output: "", errors: "main.rayo:3:9: \(error)\n"))
    }
}
