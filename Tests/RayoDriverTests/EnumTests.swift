import Testing

struct EnumTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `grouped cases share a body and only unmatched cases evaluate the guard`(mode: consuming [String]) {
        let source = """
            enum State { case idle, paused, done, running(Int) }
            func positive(_ n: Int) -> Bool { print(n); return n > 0 }
            func score(_ state: State) -> Int {
                when consume state {
                    .idle, .paused { return 1 }
                    .done { return 2 }
                    .running(n) where positive(n) { return 3 }
                    .running(_) { return 4 }
                }
            }
            func main() {
                print(score(.paused))
                print(score(.idle))
                print(score(.done))
                print(score(.running(9)))
                print(score(.running(0)))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "1\n1\n2\n9\n3\n0\n4\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a grouped match mutates and moves the field selected by each case`(mode: consuming [String]) {
        let source = """
            struct Item(var id: Int)
            enum E { case left(Item, Int), right(Int, Item) }
            func update(_ e: mutable &E) {
                when mutable e {
                    .left(item, delta), .right(delta, item) where delta > 0 { item.id += delta }
                    else {}
                }
            }
            func finish(_ e: E) -> Item {
                when consume e {
                    .left(i, _), .right(_, i) { consume i }
                }
            }
            func main() {
                var a = E.left(Item(id: 1), 4)
                var b = E.right(7, Item(id: 3))
                update(mutable a)
                update(mutable b)
                let x = finish(consume a)
                let y = finish(consume b)
                print(x.id)
                print(y.id)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n10\n", errors: ""))
    }

    @Test func `a qualified empty case can receive a method call and a shared borrow`() {
        let source = """
            enum E {
                case idle, busy(Int)
                func isIdle() -> Bool { self == .idle }
            }
            func main() {
                print(E.idle.isIdle())
                when &E.idle { .idle { print(7) } else {} }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "true\n7\n", errors: ""))
    }

    @Test func `a grouped arm evaluates its guard once after the first matching alternative`() {
        let source = """
            enum E { case pair(Int, Int) }
            func test(_ n: Int) -> Bool { print(n); return n > 0 }
            func main() {
                let e = E.pair(0, 1)
                when &e {
                    .pair(n, _), .pair(_, n) where test(n) { print(n) }
                    else { print(9) }
                }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "0\n9\n", errors: ""))
    }

    @Test func `statements before a nested branch run only on the selected path`() {
        let source = """
            enum E { case a, b }
            func pick(_ e: E, _ condition: Bool) -> Int {
                when e {
                    .a { 0 }
                    .b {
                        print(1)
                        if condition { 2 } else { 3 }
                    }
                }
            }
            func main() {
                print(pick(.a, false))
                print(pick(.b, true))
                print(pick(.b, false))
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "0\n1\n2\n1\n3\n", errors: ""))
    }

    @Test func `an exhaustive byte match runs its first middle and final arms`() {
        let arms = (0...255).map { ".byte(\($0)) { \(255 - $0) }" }.joined(separator: "\n")
        let source = """
            enum E { case byte(UInt8) }
            func invert(_ e: E) -> Int {
                when &e {
                    \(arms)
                }
            }
            func main() {
                print(invert(.byte(0)))
                print(invert(.byte(128)))
                print(invert(.byte(255)))
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "255\n127\n0\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `mutable nested payloads in a copied array leave the original unchanged`(mode: consuming [String]) {
        let source = """
            enum Reading {
                case none, sample(Int)
                static func make(_ n: Int) -> Self { .sample(n) }
                func value() -> Int {
                    when &self { .sample(n) { n } .none { -1 } }
                }
            }
            enum Packet { case data(Reading, valid: Bool), empty }
            struct Buffer(var packets: [2 of Packet])
            func show(_ b: &Buffer) {
                when &b.packets[1] {
                    .data(r, true) { print(r.value()) }
                    else { print(0) }
                }
            }
            func main() {
                let original = Buffer(packets: [.empty, .data(Reading.make(9), valid: true)])
                var other = copy original
                when mutable other.packets[1] {
                    .data(.sample(n), true) { n += 5 }
                    else {}
                }
                show(original)
                show(other)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "9\n14\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a method matches 'self' to change it in place or to take its payload`(mode: consuming [String]) {
        let source = """
            struct Hit(var damage: Int)
            enum Event {
                case idle, hit(Hit)
                mutating func grow() {
                    when mutable self {
                        .hit(h) { h.damage *= 2 }
                        .idle { self = .hit(Hit(damage: 3)) }
                    }
                }
                consuming func taken() -> Hit {
                    when consume self {
                        .hit(h) { consume h }
                        .idle { Hit(damage: 0) }
                    }
                }
            }
            func main() {
                var event = Event.idle
                event.grow()
                event.grow()
                let hit = (consume event).taken()
                print(hit.damage)
                print(Event.idle.taken().damage)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "6\n0\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `guards run only after a matching pattern and stop at the first success`(mode: consuming [String]) {
        let source = """
            enum Event { case idle, delta(Int) }
            func make() -> Event { print(1); return .delta(-3) }
            func trace(_ n: Int) -> Bool { print(n); return n > 0 }
            func main() {
                let result = when make() {
                    .idle where trace(2) { 20 }
                    .delta(0) where trace(3) { 30 }
                    .delta(n) where trace(n) { 40 }
                    .delta(-3) where trace(5) { 50 }
                    .delta where trace(6) { 60 }
                    else { 70 }
                }
                print(result)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "1\n-3\n5\n50\n", errors: ""))
    }

    @Test func `an arm calls a function whose name its pattern binds for the guard`() {
        let source = """
            enum E { case a(Int), b }
            func show() -> Bool { true }
            func f(_ e: &E) {
                when &e {
                    .a(show) where show > 0 { if show() { print(1) } }
                    else { print(0) }
                }
            }
            func main() {
                let read = E.a(3)
                let refused = E.a(0)
                f(&read)
                f(&refused)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "1\n0\n", errors: ""))
    }

    @Test func `grouped patterns bind by name when payload positions differ`() {
        let source = """
            enum Pair { case left(Int, Bool), right(Bool, Int) }
            func read(_ p: &Pair) -> Int {
                when &p {
                    .left(n, ok), .right(ok, n) where ok { n }
                    else { -1 }
                }
            }
            func main() {
                let a = Pair.left(2, true)
                let b = Pair.right(true, 4)
                let c = Pair.right(false, 6)
                print(read(a))
                print(read(b))
                print(read(c))
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "2\n4\n-1\n", errors: ""))
    }

    @Test func `a single exhaustive arm definitely initializes its result`() {
        let source = """
            enum Only { case n(Int) }
            func main() {
                let result: Int
                when Only.n(42) { .n(x) { result = x } }
                print(result)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "42\n", errors: ""))
    }

    @Test func `empty case comparisons work on either side without consuming the value`() {
        let source = """
            enum Event { case idle, hit(Int), stop }
            func main() {
                let e = Event.hit(2)
                print(.idle == e)
                print(Event.stop != e)
                print(e != Event.idle)
                when consume e { .hit(n) { print(n) } else {} }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "false\ntrue\ntrue\n2\n", errors: ""))
    }

    @Test func `a borrowed temporary lives through the selected arm`() {
        let source = """
            enum Mode { case on(Int) }
            func make() -> Mode { .on(3) }
            func main() {
                when &make() { .on(n) { print(n) } }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "3\n", errors: ""))
    }

    @Test func `an owned payload can change its fields and lend them for change`() {
        let source = """
            struct Target(var id: Int)
            enum State { case chase(Target) }
            func bump(_ t: mutable &Target) { t.id += 1 }
            func main() {
                let s = State.chase(Target(id: 4))
                when consume s {
                    .chase(t) { t.id += 2; bump(mutable t); print(t.id) }
                }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "7\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a when whose arms all return fits the function result`(mode: consuming [String]) {
        let source = """
            enum Choice { case left, right }
            func pick(_ choice: Choice) -> Int {
                when choice { .left { return 1 } .right { return 2 } }
            }
            func score(_ choice: Choice) -> Int {
                return when choice { .left { return 3 } else { return 4 } }
            }
            func constant(_ choice: Choice) -> Int {
                when choice { else { return 5 } }
            }
            func main() {
                print(pick(.left))
                print(pick(.right))
                print(score(.left))
                print(score(.right))
                print(constant(.left))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "1\n2\n3\n4\n5\n", errors: ""))
    }

    @Test func `when expressions preserve loop exits and return from the surrounding function`() {
        let source = """
            enum Action { case skip, add(Int), stop, finish }
            func sum(_ actions: &[4 of Action]) -> Int {
                var i: UInt = 0
                var total = 0
                while i < actions.count {
                    i += 1
                    let amount = when &actions[i - 1] {
                        .skip { continue }
                        .add(n) { n }
                        .stop { break }
                        .finish { return total + 1 }
                    }
                    total += amount
                }
                return total
            }
            func main() {
                let a: [4 of Action] = [.skip, .add(3), .stop, .add(2)]
                let b: [4 of Action] = [.add(1), .skip, .finish, .add(4)]
                print(sum(a))
                print(sum(b))
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "3\n2\n", errors: ""))
    }

    @Test func `an indexed subject is evaluated once and nested alternatives bind the selected part`() {
        let source = """
            enum Signal { case pulse(Int), level(Int) }
            enum Event {
                case stop, send(signal: Signal, enabled: Bool)
                static func make(_ n: Int) -> Self { .send(signal: .level(n), enabled: true) }
            }
            func index() -> UInt { print(9); return 0 }
            func main() {
                var events: [1 of Event] = [Event.make(4)]
                when mutable events[index()] {
                    .send(.pulse(n), true), .send(.level(n), true) { n += 2 }
                    else {}
                }
                let result = when &events[0] {
                    .send(.level(6), _) { 1 }
                    else { 0 }
                }
                print(result)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "9\n1\n", errors: ""))
    }

    @Test func `the first case past a byte uses a wider tag`() {
        let cases = (0...256).map { "c\($0)" }.joined(separator: ", ")
        let source = """
            enum Wide { case \(cases) }
            func main() {
                let last = Wide.c256
                print(last != .c0)
                when last { .c0 { print(0) } .c256 { print(1) } else { print(2) } }
                unsafe { print(Int(ptr(to: last).cast(to: UInt16.self).pointee)) }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "true\n1\n256\n", errors: ""))
    }

    @Test func `a single empty case can be matched for its effect`() {
        let source = """
            enum Only { case one }
            func main() {
                let s = Only.one
                when s { .one { print(1) } }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "1\n", errors: ""))
    }

    @Test func `the subject remains readable in a guard before the match consumes it`() {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                let s = Mode.on(7)
                let n = when consume s {
                    .on(x) where s != .off { x }
                    else { 0 }
                }
                print(n)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "7\n", errors: ""))
    }

    @Test(arguments: ["p.pointee = 7", "p[0] = 7"])
    func `a guard assigns through a pointer that its pattern binds`(assignment: String) {
        let source = """
            enum Slot { case full(*Int), empty }
            func main() {
                var x = 1
                let slot = Slot.full(unsafe ptr(to: mutable x))
                when &slot {
                    .full(p) where unsafe {
                        \(assignment)
                        true
                    } { print(5) }
                    else { print(0) }
                }
                print(x)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "5\n7\n", errors: ""))
    }

    @Test func `a mutable payload writes through and a failed guard leaves the owned target for the next arm`() {
        let source = """
            struct Target(var id: Int)
            enum State { case idle, chase(Target) }
            func main() {
                var s = State.chase(Target(id: 7))
                when mutable s {
                    .chase(t) { t.id += 1 }
                    .idle {}
                }
                when consume s {
                    .chase(t) where t.id > 10 { print(0) }
                    .chase(t) { let target = consume t; print(target.id) }
                    else { print(-1) }
                }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "8\n", errors: ""))
    }

    @Test func `plain enums copy implicitly and a payload enum compares with an empty case`() {
        let source = """
            enum Mode { case easy, hard }
            enum State { case chase(Int), idle }
            func main() {
                let m = Mode.hard
                let n = m
                print(n == m)
                print(m != .easy)
                let s = State.chase(3)
                print(s == .idle)
                print(State.idle == .idle)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "true\ntrue\nfalse\ntrue\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `cases store their declaration index and share an aligned payload`(mode: consuming [String]) {
        let source = """
            enum State { case idle, chase(Int), hit(amount: Int, critical: Bool) }
            func main() {
                var s: State = .idle
                unsafe {
                    let p = ptr(to: s).cast(to: UInt8.self)
                    print(Int(p.pointee))
                }
                s = State.chase(7)
                unsafe {
                    let p = ptr(to: s).cast(to: Int.self)
                    print(p[1])
                }
                s = .hit(amount: 42, critical: true)
                unsafe {
                    let p = ptr(to: s).cast(to: UInt8.self)
                    print(Int(p.pointee))
                    print(p.cast(to: Int.self)[1])
                }
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "0\n7\n2\n42\n", errors: ""))
    }
}
