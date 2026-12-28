import RayoDiagnostics
import Testing

/// Types that can't be copied, with ways to make and take their values.
private let types = """
    struct Ticket(let seat: Int): ~Copyable
    struct Hand(var ticket: Ticket)
    enum Seal: ~Copyable { case whole, broken }
    func take(_ ticket: Ticket) { _ = consume ticket }
    func take(_ hand: Hand) { _ = consume hand }
    func take(_ seal: Seal) { _ = consume seal }
    func look(_ ticket: &Ticket) {}
    func look(_ seal: &Seal) {}
    """

struct `A move-only value` {
    @Test func `is moved once, and a second move is the error for a moved place`() throws {
        let source = "func main() {\n    let t = Ticket(seat: 1)\n    take(consume t)\n    take(consume t)\n}\n\(types)"
        #expect(try errors(in: source) == [
            "4:10: error[E0302]: 't' was moved",
            "3:10: note: moved here",
        ])
    }

    @Test(arguments: [
        ("_ t: &Ticket", "t", "t", ErrorCode.moveFromParameter(name: "t", remedy: .none)),
        ("_ s: mutable &Seal", "mutable s", "s", .moveFromParameter(name: "s", remedy: .none)),
        ("_ h: &Hand", "h", "h.ticket", .moveFieldFromParameter(field: "h.ticket", parameter: "h", remedy: .none)),
        (
            "_ a: [1 of Ticket]", "[consume t]", "a[0]",
            .moveFromElement(part: ElementPart(.element, of: "a"), remedy: .none)
        ),
        ("_ p: *Ticket", "unsafe ptr(to: t)", "p.pointee", .moveFromPointee(remedy: .none)),
    ])
    func `can't be moved out of a place the code doesn't own, and no error says to copy it`(
        parameter: String,
        argument: String,
        place: String,
        error: ErrorCode,
    ) throws {
        for value in ["unsafe consume \(place)", "unsafe \(place)"] {
            let source = "func f(\(parameter)) { take(\(value)) }\nfunc main() {\n\(locals)f(\(argument))\n}\n\(types)"
            #expect(try diagnostics(in: source).map(\.code) == [error])
        }
    }

    @Test(arguments: [
        ("r", ErrorCode.moveFromReference(name: "r", remedy: .none)),
        ("r.ticket", .moveFieldFromReference(field: "r.ticket", local: "r", remedy: .none)),
    ])
    func `can't be moved through a name for its place, and no error says to copy it`(
        place: String,
        error: ErrorCode,
    ) throws {
        let source = "func main() {\n\(locals)ref let r = &h\ntake(consume \(place))\n}\n\(types)"
        #expect(try diagnostics(in: source).map(\.code) == [error])
    }

    @Test func `can't be moved out of a place that a branch only lends, and the error doesn't say to copy it`() throws {
        let value = "(if true { h } else { Hand(ticket: Ticket(seat: 1)) }).ticket"
        #expect(try diagnostics(in: "func main() {\n\(locals)take(\(value))\n}\n\(types)").map(\.code) == [
            .moveFromLentPlace(remedy: .none),
        ])
    }

    @Test func `lends a copyable part through a branch, and the error doesn't say to copy the whole`() throws {
        let source = """
            struct Badge(let level: Int, let rank: Int)
            struct Guest(var badge: Badge): ~Copyable
            func f(_ a: &Guest, _ b: &Guest, _ c: Bool) -> Badge { (if c { a } else { b }).badge }
            func main() {
                let g = Guest(badge: Badge(level: 1, rank: 2))
                _ = f(&g, &g, true)
            }
            """
        #expect(try errors(in: source) == [
            "3:56: error[E0330]: can't move a value out of a place that a branch only lends; "
                + "give the place a name first, and copy the value from there",
        ])
    }

    @Test func `is compared with a case that has no payload, which moves nothing`() throws {
        let source = """
            func main() {
                let s = Seal.whole
                let isWhole = s == .whole
                let isBroken = .broken != s
                if isWhole && isBroken { look(s) }
                take(consume s)
            }
            \(types)
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `is given by an array's literal, and taken by a loop that consumes the array`() throws {
        let source = """
            func main() {
                let t = Ticket(seat: 1)
                let all = [consume t, Ticket(seat: 2)]
                for one in consume all { take(consume one) }
            }
            \(types)
            """
        #expect(try errors(in: source) == [])
    }
}

/// The locals that the source of `main` may lend and move from.
private let locals = """
    let t = Ticket(seat: 1)
    var s = Seal.whole
    let h = Hand(ticket: Ticket(seat: 2))
    look(t)
    look(s)
    look(h.ticket)

    """
