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
        let result = try checked(source)
        #expect(result.errors.values.flatMap { $0 }.map(\.code) == [.usedAfterMove(name: "e")])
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
        let result = try checked(source)
        #expect(result.errors.values.flatMap { $0 }.map(\.code) == [.usedAfterMove(name: "h")])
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
}
