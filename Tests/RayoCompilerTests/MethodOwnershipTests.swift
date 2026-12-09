import Testing
import RayoDiagnostics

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

/// The diagnostics `rayoc --check` reports for a program whose `main` runs `body`, beside `Enemy`, each as its
/// position, code and message.
private func errorLines(inMain body: String, beside declarations: String = enemy) -> [String] {
    diagnostics("func main() {\n\(body)\n}\n\(declarations)").map(\.description)
}

/// The message of the error for moving out of the borrowed parameter `name`.
private func movingBorrowed(_ name: String) -> String {
    "can't move the borrowed parameter '\(name)'; write 'copy' before it to take a copy"
}

struct MethodOwnershipTests {
    @Test func `a 'consuming' call moves its receiver, which is the error for a moved place where used after`() {
        let body = "let e = Enemy(hp: 1, armor: 0)\n_ = e.loot()\n_ = e.isAlive()"
        #expect(errorLines(inMain: body) == ["4:5: error[E0302]: 'e' was moved"])
    }

    @Test func `a 'consuming' call on a field moves it, so the struct that held it can't be used whole`() {
        let declarations = enemy + "\nstruct World(var boss: Enemy)"
        let body = "let w = World(boss: Enemy(hp: 1, armor: 0))\n_ = w.boss.loot()\n_ = consume w"
        #expect(errorLines(inMain: body, beside: declarations)
            == ["4:5: error[E0309]: 'w.boss' was moved out of 'w', so 'w' can't be used as a whole"])
    }

    @Test func `a struct whose field a 'consuming' call took is usable again once the field is assigned`() {
        let declarations = enemy + "\nstruct World(var boss: Enemy)"
        let body = """
            var w = World(boss: Enemy(hp: 1, armor: 0))
            _ = w.boss.loot()
            w.boss = Enemy(hp: 2, armor: 0)
            _ = consume w
            """
        #expect(errorLines(inMain: body, beside: declarations) == [])
    }

    @Test func `a local that a 'consuming' call took is usable again once it is assigned`() {
        let body = "var e = Enemy(hp: 1, armor: 0)\n_ = e.loot()\ne = Enemy(hp: 2, armor: 0)\n_ = e.isAlive()"
        #expect(errorLines(inMain: body) == [])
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
    func `a 'consuming' call on a place that can't be moved from is the error for that place`(
        body: String, error: String,
    ) {
        #expect(errorLines(inMain: body).filter { $0.contains("error[") } == [error])
    }

    @Test(arguments: [("&Enemy", "16:36"), ("mutable &Enemy", "16:44")])
    func `a 'consuming' call on a borrowing parameter is the error for moving out of it`(
        type: String, position: String,
    ) {
        let declarations = enemy + "\nfunc take(_ held: \(type)) -> Int { held.loot() }"
        let body = "var e = Enemy(hp: 1, armor: 0)\n_ = take(\(type.hasPrefix("mutable") ? "mutable " : "")e)"
        #expect(errorLines(inMain: body, beside: declarations).filter { $0.contains("error[") }
            == ["\(position): error[E0301]: \(movingBorrowed("held"))"])
    }

    @Test(arguments: [("func", "6:20"), ("mutating func", "6:29")])
    func `'consume self' in a plain or a 'mutating' method is the error for a place that can't be moved from`(
        declaration: String, position: String,
    ) {
        let declarations = "struct S(var hp: Int) {\n    \(declaration) f() { _ = consume self }\n}"
        #expect(errorLines(inMain: "var s = S(hp: 1)\ns.f()", beside: declarations)
            == ["\(position): error[E0301]: \(movingBorrowed("self"))"])
    }

    @Test func `a bare call of a 'consuming' method in a plain method is the error for moving 'self'`() {
        let declarations = "struct S(var hp: Int) {\n    consuming func end() {}\n    func f() { end() }\n}"
        #expect(errorLines(inMain: "let s = S(hp: 1)\ns.f()", beside: declarations)
            == ["7:16: error[E0301]: \(movingBorrowed("self"))"])
    }

    @Test func `a 'consuming' method that never reads 'self' compiles`() {
        let declarations = "struct Ticket(let id: Int) {\n    consuming func use() {}\n}"
        #expect(errorLines(inMain: "Ticket(id: 1).use()", beside: declarations) == [])
    }

    @Test(arguments: [
        ("boss.absorb(boss)", "3:13: error[E0312]: 'boss' can't be used while 'boss' is mutably borrowed"),
        ("boss.swapHp(mutable boss)", "3:21: error[E0312]: 'boss' can't be used while 'boss' is mutably borrowed"),
    ])
    func `a 'mutating' call that also lends its receiver is the exclusivity error`(call: String, error: String) {
        #expect(errorLines(inMain: "var boss = Enemy(hp: 1, armor: 0)\n\(call)") == [error])
    }

    @Test func `a receiver lent beside an argument of the same place is the error an argument would be`() {
        let declarations = enemy + "\nfunc absorb(_ e: mutable &Enemy, _ other: &Enemy) { e.hp += other.hp }"
        let body = "var boss = Enemy(hp: 1, armor: 0)\nboss.absorb(boss)\nabsorb(mutable boss, boss)"
        #expect(errorLines(inMain: body, beside: declarations) == [
            "3:13: error[E0312]: 'boss' can't be used while 'boss' is mutably borrowed",
            "4:22: error[E0312]: 'boss' can't be used while 'boss' is mutably borrowed",
        ])
    }

    @Test func `a 'mutating' call's argument that reads its receiver is read before the call borrows it`() {
        #expect(errorLines(inMain: "var boss = Enemy(hp: 10, armor: 0)\nboss.takeHit(boss.hp)") == [])
    }

    @Test func `an argument read for a 'mutable' parameter's call is read before the call borrows the place`() {
        let declarations = enemy + "\nfunc hit(_ e: mutable &Enemy, _ d: Int) { e.hp -= d }"
        #expect(errorLines(inMain: "var b = Enemy(hp: 10, armor: 0)\nhit(mutable b, b.hp)", beside: declarations)
            == [])
    }
}
