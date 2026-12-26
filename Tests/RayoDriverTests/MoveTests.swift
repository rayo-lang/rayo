import Testing

struct MoveTests {
    @Test("a 'consume', an assignment and a 'return' move a local's value, in debug and in release",
          arguments: [["--debug"], ["--release"]])
    func moves(mode: [String]) {
        let source = """
            func main() {
                var a = 1
                let b = consume a
                a = 2
                var c: Int
                c = consume b
                print(a)
                print(c)
                print(answer())
            }
            func answer() -> Int {
                let x = 42
                return x
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "2\n1\n42\n", errors: ""))
    }

    // `Wide` is passed and returned through memory, so a call that took `w` too early, or wrote its result over it,
    // would read another value.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a call reads the values it is passed, then takes the places it consumes, as they are when it begins`(
        mode: [String],
    ) {
        let source = """
            struct Hit(var damage: Int)
            struct Wide(var count: Int, var hit: Hit, var rest: [4 of Int]) {
                consuming func finish(_ count: Int) -> Int { self.count * 10 + count }
                consuming func turned(_ first: Int, _ last: Int) -> Wide {
                    Wide(count: last, hit: Hit(damage: count), rest: [first, hit.damage, rest[0], rest[1]])
                }
            }
            struct Strike(let hit: Hit, let damage: Int)
            enum State { case idle, struck(Hit, Int) }
            func wide() -> Wide { Wide(count: 1, hit: Hit(damage: 2), rest: [3, 4, 5, 6]) }
            func grow(_ w: mutable &Wide) -> Int {
                w.count += 1
                return w.count
            }
            func show(_ w: &Wide) {
                print(w.count)
                print(w.hit.damage)
                for n in &w.rest { print(n) }
            }
            func main() {
                var w = wide()
                w = w.turned(w.rest[3], w.rest[2])
                show(w)
                w = Wide(count: w.hit.damage, hit: consume w.hit, rest: [w.count, 7, 8, 9])
                show(w)
                let strike = Strike(hit: consume w.hit, damage: w.hit.damage)
                print(strike.hit.damage + strike.damage)
                let v = wide()
                when State.struck(consume v.hit, v.hit.damage) {
                    .struck(hit, damage) { print(hit.damage * 10 + damage) }
                    .idle {}
                }
                var u = wide()
                print(u.finish(grow(mutable u)))
                var x = wide()
                let turned = (unsafe {
                    print(x.count)
                    consume x
                }).turned(grow(mutable x), x.count)
                print(turned.hit.damage * 10 + turned.count)
            }
            """
        // Each `show` prints a count, a damage, then the four others.
        let shown = [[5, 1, 6, 2, 3, 4], [1, 1, 5, 7, 8, 9]].joined()
        let output = (shown + [2, 22, 22, 1, 22]).map { "\($0)\n" }.joined()
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }
}
