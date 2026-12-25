import RayoDiagnostics
import Testing

struct EnumTests {
    @Test(arguments: [
        ".idle {} .hit(h) { show(h) }",
        ".hit(h) where h.damage > 0 { show(h) } else {}",
        "else {}",
    ])
    func `every selected arm consumes the subject even without a binding`(arms: consuming String) throws {
        let source = """
            enum Event { case idle, hit(Hit) }
            func main() {
                let e = Event.hit(Hit(damage: 2))
                when consume e { \(arms) }
                _ = copy e
            }
            """
        #expect(try diagnostics(in: source).map(\.code) == [.usedAfterMove(name: "e")])
    }

    @Test(arguments: ["&e", "copy e"])
    func `a borrow or explicit copy leaves the original available`(subject: consuming String) throws {
        let source = """
            enum Event { case hit(Hit) }
            func main() {
                let e = Event.hit(Hit(damage: 2))
                when \(subject) { .hit(h) { show(h) } }
                when consume e { .hit(h) { show(h) } }
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        ("let other = consume e\n    keep(consume other)", [ErrorCode.usedAfterMove(name: "e")]),
        ("keep(consume e)", [.usedAfterMove(name: "e")]),
        ("let other = copy e\n    keep(consume other)", []),
        ("keep(copy e)", []),
    ])
    func `a move of an enum with payloads ends its use, and a copy leaves both usable`(
        statement: borrowing String,
        expected: borrowing [ErrorCode],
    ) throws {
        let source = """
            enum Event { case idle, hit(Hit) }
            func keep(_ e: Event) { _ = consume e }
            func main() {
                let e = Event.hit(Hit(damage: 2))
                \(copy statement)
                when &e { .hit(h) { show(h) } .idle {} }
            }
            """
        #expect(try diagnostics(in: source).map(\.code) == copy expected)
    }

    @Test func `moving a payload into its case transfers ownership`() throws {
        let source = """
            enum Event { case hit(Hit) }
            func main() {
                let h = Hit(damage: 3)
                let e = Event.hit(consume h)
                show(h)
                when &e { .hit(value) { show(value) } }
            }
            """
        #expect(try diagnostics(in: source).map(\.code) == [.usedAfterMove(name: "h")])
    }

    @Test func `a mutable payload releases the subject after its last use`() throws {
        let source = """
            enum Event { case hit(Hit), idle }
            func main() {
                var e = Event.hit(Hit(damage: 2))
                when mutable e {
                    .hit(h) { h.damage += 1; show(h); e = .idle }
                    .idle {}
                }
                _ = consume e
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a consuming match reports a borrowed parameter once across all arms`() throws {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                let m = Mode.on(3)
                show(m)
            }
            func show(_ m: &Mode) {
                when consume m {
                    .off {}
                    .on(n) { _ = n }
                }
            }
            """
        let issues = try errors(in: source)
        #expect(issues.count == 1)
        #expect(issues.first?.contains("can't move the borrowed parameter 'm'") == true)
    }

    @Test(arguments: [
        ("changed", "can't move the borrowed parameter 'changed'"),
        ("lamp.mode", "can't move 'lamp.mode' out of the borrowed parameter 'lamp'"),
        ("modes[0]", "can't move an element out of 'modes'"),
        ("borrowed", "can't move 'borrowed', which refers to a place"),
        ("self", "can't move the borrowed parameter 'self'"),
    ])
    func `a match can't consume a place that can't be moved from`(
        subject: borrowing String,
        message: borrowing String,
    ) throws {
        let source = """
            enum Mode {
                case off, on(Int)
                func f(_ changed: mutable &Mode, _ lamp: &Lamp) {
                    let modes: [2 of Mode] = [.off, .on(1)]
                    ref let borrowed = &modes[1]
                    when consume \(copy subject) { .on(n) { show(n) } .off {} }
                }
            }
            struct Lamp(var mode: Mode)
            func main() {
                var mode = Mode.off
                let lamp = Lamp(mode: .on(2))
                lamp.mode.f(mutable mode, lamp)
            }
            """
        #expect(try diagnostics(in: source).map(\.code.message) == [
            "\(copy message); write 'copy' before it to take a copy",
        ])
    }

    @Test func `a payload's name can't be assigned under a match that only borrows its subject`() throws {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                var m = Mode.on(1)
                when &m { .on(n) { n = 2 } .off {} }
                m = .off
                _ = consume m
            }
            """
        #expect(try diagnostics(in: source).map(\.code) == [.letAssignedTwice(name: "n")])
    }
}
