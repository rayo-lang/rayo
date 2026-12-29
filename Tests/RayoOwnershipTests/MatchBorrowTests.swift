import Testing

/// The enum the tests match on, and functions that change what they are lent.
private let declarations = """
    enum Mode { case off, on(Int) }
    func reset(_ m: mutable &Mode) -> Bool { m = .off; return true }
    func read(_ m: &Mode) {}
    func add(_ a: mutable &Int, _ b: &Int) { a += b }
    """

/// The errors of a `main` that runs `body`, whose first line is the source's second, each followed by its notes.
private func errors(inMain body: borrowing String) throws -> [String] {
    try errors(in: "func main() {\n\(body)\n}\n\(declarations)")
}

/// How long a match borrows its subject, and what its arms and guards may do with the subject and its payload.
struct MatchBorrowTests {
    @Test(arguments: ["return", "break", "continue"])
    func `a guard can't move its subject, even where it then leaves the match`(jump: borrowing String) throws {
        let body = """
                while true {
                    let m = Mode.on(1)
                    when &m {
                        .on where if true { _ = consume m; \(jump) } else { true } {}
                        else {}
                    }
                    break
                }
            """
        #expect(try errors(inMain: body) == [
            "5:37: error[E0314]: 'm' can't be moved while 'm' is borrowed",
            "4:14: note: borrowed here",
        ])
    }

    @Test(arguments: ["&m", "mutable m", "consume m"])
    func `a guard that never ends can't change its subject`(subject: String) throws {
        let body = """
                var m = Mode.on(1)
                when \(subject) {
                    .on where if true { while true { _ = reset(mutable m) } } else { true } {}
                    else {}
                }
            """
        let reported = try errors(inMain: body)
        #expect(reported.count == 2)
        #expect(reported.first?.hasPrefix("4:60: error[") == true)
        #expect(reported.last?.hasPrefix("3:10: note: ") == true)
    }

    @Test func `a guard that assigns a name its pattern binds is told only that the name is a 'let'`() throws {
        let body = """
                let m = Mode.on(1)
                when &m {
                    .on(n) where unsafe { n = 2
                        true } {}
                    else {}
                }
            """
        #expect(try errors(inMain: body) == ["4:31: error[E0306]: 'n' is a 'let', so it can't be assigned again"])
    }

    @Test func `a guard inside another guard keeps the subjects of both matches borrowed`() throws {
        let body = """
                let a = Mode.on(1)
                let b = Mode.on(2)
                when &a {
                    .on where when &b {
                        .on where if true { _ = consume a; _ = consume b; return } else { true } { true }
                        else { false }
                    } {}
                    else {}
                }
            """
        #expect(try errors(inMain: body) == [
            "6:37: error[E0314]: 'a' can't be moved while 'a' is borrowed",
            "4:10: note: borrowed here",
            "6:52: error[E0314]: 'b' can't be moved while 'b' is borrowed",
            "5:24: note: borrowed here",
        ])
    }

    @Test(arguments: [
        ".off {} .on {}",
        ".on(x) where x > 0 { show(x) } .on(x) { show(x) } .off {}",
    ])
    func `a match that consumes a borrowed subject gets one error, with a note for each borrow`(
        arms: borrowing String,
    ) throws {
        let body = """
                let m = Mode.on(1)
                ref let r = &m
                ref let q = &m
                when consume m { \(arms) }
                read(r)
                read(q)
            """
        #expect(try errors(inMain: body) == [
            "5:10: error[E0314]: 'm' can't be moved while 'm' is borrowed",
            "3:17: note: borrowed here",
            "4:17: note: borrowed here",
        ])
    }

    @Test func `an arm's own borrow is noted beside those of the other arms, in the order of the source`() throws {
        let body = """
                let m = Mode.on(1)
                ref let r = &m
                ref let q = &m
                when consume m { .off { read(q) } .on { read(r) } }
            """
        #expect(try errors(inMain: body) == [
            "5:10: error[E0314]: 'm' can't be moved while 'm' is borrowed",
            "3:17: note: borrowed here",
            "4:17: note: borrowed here",
        ])
    }

    @Test func `two moves that the source writes apart get an error each`() throws {
        let body = """
                let m = Mode.on(1)
                ref let r = &m
                if true { _ = consume m } else { _ = consume m }
                read(r)
            """
        #expect(try errors(inMain: body) == [
            "4:19: error[E0314]: 'm' can't be moved while 'm' is borrowed",
            "3:17: note: borrowed here",
            "4:42: error[E0314]: 'm' can't be moved while 'm' is borrowed",
            "3:17: note: borrowed here",
        ])
    }

    @Test(arguments: [
        ("consume m", ".on where if true { _ = reset(mutable m); return } else { true } {}", 47),
        ("consume m", ".on(x) where reset(mutable m) { show(x) }", 36),
        ("unsafe consume m", ".on where if true { _ = reset(mutable m); return } else { true } {}", 47),
        ("unsafe consume m", ".on(x) where reset(mutable m) { show(x) }", 36),
    ])
    func `a guard can't change the subject of a match that consumes it`(
        subject: borrowing String,
        arm: borrowing String,
        column: borrowing Int,
    ) throws {
        let body = """
                var m = Mode.on(1)
                when \(subject) {
                    \(arm)
                    else {}
                }
            """
        #expect(try errors(inMain: body) == [
            "4:\(column): error[E0313]: 'm' can't change while 'm' is borrowed",
            "3:10: note: borrowed here",
        ])
    }

    @Test(arguments: ["consume m", "unsafe consume m", "(unsafe { consume m })"])
    func `a guard can read the subject of a match that consumes it`(subject: borrowing String) throws {
        let body = """
                let m = Mode.on(1)
                when \(subject) {
                    .on where m == .off {}
                    else {}
                }
            """
        #expect(try errors(inMain: body) == [])
    }

    @Test func `a mutable payload keeps its whole enum exclusive until its last use`() throws {
        let body = """
                var m = Mode.on(3)
                when mutable m {
                    .on(x) {
                        m = .off
                        x += 1
                    }
                    else {}
                }
                _ = m == .off
            """
        #expect(try errors(inMain: body) == [
            "5:13: error[E0312]: 'm' can't be used while 'm' is mutably borrowed",
            "3:10: note: mutably borrowed here",
        ])
    }

    @Test func `a match on a mutable payload keeps that payload exclusive until its own payload's last use`() throws {
        let source = """
            enum Outer { case wrap(Mode) }
            func main() {
                var e = Outer.wrap(.on(1))
                when mutable e {
                    .wrap(inner) {
                        when mutable inner {
                            .on(x) { inner = .off; x += 1 }
                            .off {}
                        }
                    }
                }
            }
            \(declarations)
            """
        #expect(try errors(in: source) == [
            "7:26: error[E0312]: 'inner' can't be used while 'inner' is mutably borrowed",
            "6:18: note: mutably borrowed here",
        ])
    }

    @Test func `a call can't change a mutable payload and read it too`() throws {
        let body = "    var m = Mode.on(1)\n    when mutable m { .on(x) { add(mutable x, x) } .off {} }"
        #expect(try errors(inMain: body) == [
            "3:46: error[E0312]: 'x' can't be used while 'x' is mutably borrowed",
            "3:43: note: mutably borrowed here",
        ])
    }

    @Test func `a call can change one mutable payload and read another of the same case`() throws {
        let source = """
            enum Pair { case both(Int, Int) }
            func main() {
                var p = Pair.both(1, 2)
                when mutable p { .both(x, y) { add(mutable x, y) } }
            }
            \(declarations)
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [("&m", 28), ("mutable m", 35)])
    func `a payload can't be moved out of an enum that its match borrows`(
        subject: borrowing String,
        column: borrowing Int,
    ) throws {
        let body = """
                var m = Mode.on(1)
                when \(subject) { .on(x) { _ = consume x } .off {} }
                m = .off
                _ = consume m
            """
        #expect(try errors(inMain: body) == [
            "3:\(column): error[E0316]: can't move 'x', which refers to a place; write 'copy' before it to take a copy",
        ])
    }

    @Test func `a field of a payload can't be moved out of an enum that its match borrows`() throws {
        let source = """
            enum Event { case hit(Hit) }
            func main() {
                var e = Event.hit(Hit(damage: 2))
                when mutable e { .hit(h) { _ = consume h.damage } }
            }
            """
        #expect(try errors(in: source) == [
            "4:36: error[E0317]: can't move 'h.damage' out of 'h', which refers to a place; write 'copy' before it to "
                + "take a copy",
        ])
    }
}
