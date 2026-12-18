import RayoDriver
import Testing

struct EnumTests {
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
                unsafe { print(Int(ptr(to: last).cast(to: UInt16.self).pointee)) }
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "true\n256\n", errors: ""))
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
