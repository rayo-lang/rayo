import Testing

/// `Enemy`, with a plain, a `mutating` and a `consuming` method, and methods that take another `Enemy`.
private let enemy = """
    struct Enemy(var hp: Int, let armor: Int) {
        func isAlive() -> Bool { hp > 0 }
        mutating func takeHit(_ damage: Int) { hp -= damage }
        consuming func loot() -> Int { hp + armor }
        mutating func absorb(_ other: &Enemy) { hp += other.hp }
        mutating func swapHp(_ other: mutable &Enemy) {
            let mine = hp
            hp = other.hp
            other.hp = mine
        }
    }
    """

/// The errors of a `main` that runs `body`, whose first line is the source's second, each followed by its notes. The
/// source goes on with `declarations`.
private func errors(inMain body: borrowing String, beside declarations: borrowing String = enemy) throws -> [String] {
    try errors(in: "func main() {\n\(body)\n}\n\(declarations)")
}

/// The message of the error for moving out of the borrowed parameter `name`.
private func movingBorrowedMessage(_ name: borrowing String) -> String {
    "error[E0301]: can't move the borrowed parameter '\(name)'; write 'copy' before it to take a copy"
}

struct MethodTests {
    @Test func `a 'consuming' call moves its receiver, so a use after it is reported`() throws {
        let body = "let e = Enemy(hp: 1, armor: 0)\n_ = e.loot()\n_ = e.isAlive()"
        #expect(try errors(inMain: body) == ["4:5: error[E0302]: 'e' was moved", "3:5: note: moved here"])
    }

    @Test func `a 'consuming' call on a field moves it, so the struct that held it can't be used whole`() throws {
        let declarations = enemy + "\nstruct World(var boss: Enemy)"
        let body = "let w = World(boss: Enemy(hp: 1, armor: 0))\n_ = w.boss.loot()\n_ = consume w"
        #expect(try errors(inMain: body, beside: declarations) == [
            "4:5: error[E0309]: 'w.boss' was moved out of 'w', so 'w' can't be used as a whole",
            "3:5: note: moved here",
        ])
    }

    @Test(arguments: [
        (
            "let a = [Enemy(hp: 1, armor: 0)]\n_ = a[0].loot()",
            "3:5: error[E0315]: can't move an element out of 'a'; write 'copy' before it to take a copy",
        ),
        (
            "let b = Enemy(hp: 1, armor: 0)\nref let r = &b\n_ = r.loot()",
            "4:5: error[E0316]: can't move 'r', which refers to a place; write 'copy' before it to take a copy",
        ),
        (
            "var b = Enemy(hp: 1, armor: 0)\nlet p = unsafe ptr(to: mutable b)\n_ = unsafe p.pointee.loot()",
            "4:12: error[E0319]: can't move a value out of the place a pointer points to; "
                + "write 'copy' before it to take a copy",
        ),
    ])
    func `a 'consuming' call on a place that can't be moved from is reported as any move out of it is`(
        body: borrowing String,
        error: borrowing String,
    ) throws {
        #expect(try errors(inMain: body) == [copy error])
    }

    @Test(arguments: [
        "let s = State.idle\n_ = s.next()\n_ = s.next()",
        "let s = [State.idle]\n_ = s[0].next()\n_ = s[0].next()",
        "let s = State.idle\nref let r = &s\n_ = r.next()\n_ = r.next()",
        "var s = State.idle\nlet p = unsafe ptr(to: mutable s)\n_ = unsafe p.pointee.next()",
        "let s = State.idle\n_ = twice(s)",
        "let c = true\nlet s = State.idle\n_ = (if c { s } else { s }).next()\n_ = s.next()",
    ])
    func `a 'consuming' call copies a receiver that is implicitly copyable`(body: borrowing String) throws {
        let declarations = """
            enum State {
                case idle
                case chase
                consuming func next() -> Int { 1 }
                func ahead() -> Int { next() + next() }
            }
            func twice(_ s: &State) -> Int { s.next() + s.next() }
            """
        #expect(try errors(inMain: body, beside: declarations) == [])
    }

    @Test(arguments: [("&Enemy", "e", "16:36"), ("mutable &Enemy", "mutable e", "16:44")])
    func `a 'consuming' call on a borrowing parameter is reported as a move out of it`(
        type: borrowing String,
        argument: borrowing String,
        position: borrowing String,
    ) throws {
        let declarations = enemy + "\nfunc take(_ held: \(type)) -> Int { held.loot() }"
        let body = "var e = Enemy(hp: 1, armor: 0)\n_ = take(\(argument))"
        #expect(try errors(inMain: body, beside: declarations) == ["\(position): \(movingBorrowedMessage("held"))"])
    }

    @Test(arguments: [
        ("func f() { _ = consume self }", "6:20"),
        ("mutating func f() { _ = consume self }", "6:29"),
        ("func f() { end() }", "6:16"),
    ])
    func `a plain or a 'mutating' method can't move 'self', with 'consume' or by calling a 'consuming' method`(
        method: borrowing String,
        position: borrowing String,
    ) throws {
        let declarations = "struct S(var hp: Int) {\n    \(method)\n    consuming func end() {}\n}"
        #expect(try errors(inMain: "var s = S(hp: 1)\ns.f()", beside: declarations)
            == ["\(position): \(movingBorrowedMessage("self"))"])
    }

    @Test func `a 'consuming' method may leave 'self' unread`() throws {
        let declarations = "struct Ticket(let id: Int) {\n    consuming func use() {}\n}"
        #expect(try errors(inMain: "Ticket(id: 1).use()", beside: declarations) == [])
    }

    @Test(arguments: [("swapHp(mutable boss)", 21), ("absorb(boss)", 13)])
    func `a 'mutating' call that also lends its receiver as an argument is a conflict`(
        call: borrowing String,
        column: borrowing Int,
    ) throws {
        #expect(try errors(inMain: "var boss = Enemy(hp: 1, armor: 0)\nboss.\(call)") == [
            "3:\(column): error[E0312]: 'boss' can't be used while 'boss' is mutably borrowed",
            "3:1: note: mutably borrowed here",
        ])
    }

    @Test func `an argument that reads a 'mutating' call's receiver is read before the call borrows it`() throws {
        #expect(try errors(inMain: "var boss = Enemy(hp: 10, armor: 0)\nboss.takeHit(boss.hp)") == [])
    }
}
