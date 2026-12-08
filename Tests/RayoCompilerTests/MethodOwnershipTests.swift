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

struct MethodOwnershipTests {
    @Test func `a 'consuming' call moves its receiver, which is the error for a moved place where used after`() {
        let body = "let e = Enemy(hp: 1, armor: 0)\n_ = e.loot()\n_ = e.isAlive()"
        #expect(errorLines(inMain: body) == ["4:5: error[E0302]: 'e' was moved"])
    }

    @Test func `a 'consuming' call on a field moves it, so the struct that held it can't be used whole`() {
        let declarations = enemy + "\nstruct World(var boss: Enemy)"
        let body = "let w = World(boss: Enemy(hp: 1, armor: 0))\n_ = w.boss.loot()\n_ = consume w"
        #expect(errorLines(inMain: body, beside: declarations).first?.contains("error[E0309]") == true)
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

    @Test(arguments: ["&Enemy", "mutable &Enemy"])
    func `a 'consuming' call on a borrowing parameter is the error for moving out of it`(type: String) {
        let declarations = enemy + "\nfunc take(_ e: \(type)) -> Int { e.loot() }"
        let body = "var e = Enemy(hp: 1, armor: 0)\n_ = take(\(type.hasPrefix("mutable") ? "mutable " : "")e)"
        let errors = errorLines(inMain: body, beside: declarations)
        #expect(errors.contains { $0.contains("'e'") && $0.contains("error[E03") }, "\(errors)")
    }

    @Test(arguments: ["func", "mutating func"])
    func `'consume self' in a plain or a 'mutating' method is the error for a place that can't be moved from`(
        declaration: String,
    ) {
        let declarations = "struct S(var hp: Int) {\n    \(declaration) f() { _ = consume self }\n}"
        let errors = errorLines(inMain: "var s = S(hp: 1)\ns.f()", beside: declarations)
        #expect(errors.contains { $0.contains("'self'") && $0.contains("error[E03") }, "\(errors)")
    }

    @Test func `a bare call of a 'consuming' method in a plain method is the error for moving 'self'`() {
        let declarations = "struct S(var hp: Int) {\n    consuming func end() {}\n    func f() { end() }\n}"
        let errors = errorLines(inMain: "let s = S(hp: 1)\ns.f()", beside: declarations)
        #expect(errors.contains { $0.contains("'self'") && $0.contains("error[E03") }, "\(errors)")
    }

    @Test func `a 'consuming' method that never reads 'self' compiles`() {
        let declarations = "struct Ticket(let id: Int) {\n    consuming func use() {}\n}"
        #expect(errorLines(inMain: "Ticket(id: 1).use()", beside: declarations) == [])
    }

    @Test(arguments: ["boss.absorb(boss)", "boss.swapHp(mutable boss)"])
    func `a 'mutating' call that also lends its receiver is the exclusivity error`(call: String) {
        let errors = errorLines(inMain: "var boss = Enemy(hp: 1, armor: 0)\n\(call)")
        #expect(errors.first?.contains("error[E0312]") == true, "\(errors)")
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
