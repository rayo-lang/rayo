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

    // `Wide` is passed and returned through memory, so a call that took a branch's place too early would read another
    // value than the one that the later argument leaves there.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a call takes the place that the branch which runs consumes, as the place is when the call begins`(
        mode: [String],
    ) {
        let source = """
            struct Hit(var damage: Int)
            struct Wide(var count: Int, var hit: Hit, var rest: [4 of Int]) {
                consuming func plus(_ n: Int) -> Int { (count + hit.damage + rest[3]) * 100 + n }
            }
            struct Strike(let hit: Hit, let damage: Int)
            enum State { case idle, struck(Hit, Int) }
            func wide(_ n: Int) -> Wide { Wide(count: n, hit: Hit(damage: n), rest: [0, 0, 0, n]) }
            func grow(_ w: mutable &Wide) -> Int {
                w.count += 1
                w.rest[3] += 1
                return w.count
            }
            func show(_ w: Wide, _ n: Int) { print(w.plus(n)) }
            func again(_ w: Wide, _ n: Int) -> Wide { Wide(count: n, hit: consume w.hit, rest: [w.count, 0, 0, 7]) }
            func shown(_ s: State) {
                when consume s {
                    .struck(hit, damage) { print(hit.damage * 10 + damage) }
                    .idle { print(0) }
                }
            }
            func f(_ c: Bool, _ s: &State) {
                // A later argument gives the place another value, changes it or reads it.
                var p = wide(1)
                print(p.count)
                show(if c { consume p } else { wide(3) }, unsafe {
                    p = wide(2)
                    0
                })
                p = wide(4)
                show(if c { consume p } else { wide(3) }, p.count)
                p = wide(4)
                show(when &s { .struck { consume p } .idle { wide(3) } }, grow(mutable p))

                // A receiver, an initializer and an enum case take one the same way.
                p = wide(5)
                print((if c { consume p } else { wide(3) }).plus(grow(mutable p)))
                p = wide(6)
                let strike = Strike(hit: if c { consume p.hit } else { Hit(damage: 3) }, damage: p.hit.damage)
                print(strike.hit.damage * 10 + strike.damage)
                p = wide(7)
                shown(State.struck(if c { consume p.hit } else { Hit(damage: 3) }, p.hit.damage))

                // Each branch consumes a place of its own, and a loop does so on each pass.
                p = wide(8)
                show(if c {
                    let q = wide(9)
                    consume q
                } else { consume p }, p.count)
                var n = 0
                p = wide(0)
                while n < 3 {
                    p = again(if c { consume p } else { wide(n) }, p.count + 1)
                    n += 1
                }
                show(consume p, n)
            }
            func main() {
                let struck = State.struck(Hit(damage: 0), 0)
                f(true, struck)
                let idle = State.idle
                f(false, idle)
            }
            """
        let consumed = [1, 600, 1204, 1405, 1706, 66, 77, 2708, 1003]
        let made = [1, 900, 904, 905, 906, 36, 37, 2408, 1203]
        let output = (consumed + made).map { "\($0)\n" }.joined()
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `values that are never copied move through calls, arrays, matches and comparisons`(mode: [String]) {
        let source = """
            struct Ticket(let seat: Int): ~Copyable {
                consuming func punched() -> Ticket { Ticket(seat: seat + 100) }
            }
            enum Seal: ~Copyable { case whole, broken }
            enum Fare: ~Copyable { case free, paid(ticket: Ticket, Seal) }
            func seat(of ticket: Ticket) -> Int { ticket.seat }
            func main() {
                let first = Ticket(seat: 1)
                let row = [first.punched(), Ticket(seat: 2)]
                for ticket in consume row { print(seat(of: consume ticket)) }
                let seal = Seal.broken
                print(seal == .broken)
                let fare = Fare.paid(ticket: Ticket(seat: 3), consume seal)
                print(fare == .free)
                when consume fare {
                    .paid(ticket, stamp) {
                        print(ticket.seat)
                        print(stamp != .whole)
                    }
                    .free { print(0) }
                }
            }
            """
        let output = "101\n2\ntrue\nfalse\n3\ntrue\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }
}
