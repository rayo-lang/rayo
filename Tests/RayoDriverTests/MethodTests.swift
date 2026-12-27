import Testing

/// `Enemy`, with a plain, a `mutating` and a `consuming` method, and static functions that make one.
private let enemy = """
    struct Enemy(var hp: Int, let armor: Int) {
        func isAlive() -> Bool { hp > 0 }
        mutating func takeHit(_ damage: Int) {
            if isAlive() { hp -= damage }
        }
        consuming func loot() -> Int { hp + armor }
        static func grunt() -> Self { Self(hp: 10, armor: 1) }
        static func boss(hp: Int) -> Enemy { Enemy(hp: copy hp, armor: 5) }
    }
    func makeEnemy() -> Enemy { Enemy(hp: 7, armor: 2) }
    """

/// What running `body`, as `main`'s, beside `declarations`, prints, in the build `mode` names.
private func output(of body: String, beside declarations: String = enemy, mode: [String]) -> CommandResult {
    run("func main() {\n\(body)\n}\n\(declarations)", options: mode)
}

/// A run that ends with 0 and prints `lines`, one to a line.
private func printing(_ lines: String...) -> CommandResult {
    CommandResult(exitCode: 0, output: lines.map { "\($0)\n" }.joined(), errors: "")
}

private let modes = [["--debug"], ["--release"]]

struct MethodTests {
    @Test(arguments: modes)
    func `a 'consuming' method runs on a copy of an implicitly copyable receiver`(mode: [String]) {
        let declarations = """
            enum State {
                case idle
                case chase
                consuming func next() -> State { if self == .idle { .chase } else { .idle } }
                consuming func number() -> Int { if self == .idle { 0 } else { 1 } }
            }
            func after(_ s: &State) -> Int { s.next().number() * 10 + s.number() }
            """
        let body = "let s = State.chase\nprint(s.next().number())\nprint(s.number())\nprint(after(s))"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("0", "1", "1"))
    }

    @Test(arguments: modes)
    func `a struct's plain, 'mutating' and 'consuming' methods, declared in any order, call later ones and themselves`(
        mode: [String],
    ) {
        let declarations = """
            struct Counter(var n: Int) {
                consuming func total() -> Int { doubled() + n }
                mutating func bump() { n = tripled() }
                func doubled() -> Int { tripled() - n }
                func tripled() -> Int { n * 3 }
                func sum(_ k: Int) -> Int {
                    if k == 0 { return 0 }
                    return k + sum(k - 1)
                }
            }
            """
        let body = "var c = Counter(n: 4)\nprint(c.doubled())\nprint(c.sum(4))\nc.bump()\nprint(c.total())"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("8", "10", "36"))
    }

    @Test(arguments: modes)
    func `methods share a name where their labels or types differ, and a number takes its default type`(
        mode: [String],
    ) {
        let declarations = """
            struct S {
                func f(_ x: Int) -> Int { x * 0 + 1 }
                func f(_ x: Int8) -> Int { Int(x) * 0 + 2 }
                func f(by x: Int) -> Int { x * 0 + 3 }
                func f(_ x: Bool) -> Int {
                    _ = x
                    return 4
                }
            }
            """
        let body = "let s = S()\nprint(s.f(1))\nprint(s.f(Int8(1)))\nprint(s.f(by: 1))\nprint(s.f(true))"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("1", "2", "3", "4"))
    }

    @Test(arguments: modes)
    func `two structs' methods of one name and signature each reach their own`(mode: [String]) {
        let declarations = """
            struct A(let v: Int) {
                func value() -> Int { v }
            }
            struct B(let v: Int) {
                func value() -> Int { v * 10 }
            }
            """
        let body = "let a = A(v: 1)\nlet b = B(v: 2)\nprint(a.value())\nprint(b.value())"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("1", "20"))
    }

    @Test(arguments: modes)
    func `a plain method reads fields and calls methods with and without 'self', which mean the same`(
        mode: [String],
    ) {
        let declarations = """
            struct E(var hp: Int) {
                func isAlive() -> Bool { hp > 0 }
                func same() -> Bool { self.hp == hp && self.isAlive() == isAlive() }
            }
            """
        #expect(output(of: "print(E(hp: 3).same())", beside: declarations, mode: mode) == printing("true"))
    }

    @Test(arguments: modes)
    func `a 'mutating' method changes the caller's value, by its fields and by assigning 'self'`(mode: [String]) {
        let declarations = """
            struct E(var hp: Int, let armor: Int) {
                mutating func hit(_ damage: Int) {
                    hp -= damage
                    self.hp -= damage
                }
                mutating func reset() { self = E(hp: 0, armor: 0) }
            }
            """
        let body = "var e = E(hp: 10, armor: 3)\ne.hit(2)\nprint(e.hp)\ne.reset()\nprint(e.hp)\nprint(e.armor)"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("6", "0", "0"))
    }

    @Test(arguments: modes)
    func `a 'consuming' method moves a field out of 'self', returns it whole, and changes it before`(
        mode: [String],
    ) {
        let declarations = """
            struct Item(let weight: Int)
            struct Bag(var item: Item, var count: Int) {
                consuming func take() -> Item { consume self.item }
                consuming func emptied() -> Bag {
                    count = 0
                    return consume self
                }
                consuming func retire() { }
            }
            """
        let body = """
            let a = Bag(item: Item(weight: 4), count: 2)
            print(a.take().weight)
            let b = Bag(item: Item(weight: 1), count: 3)
            print(b.emptied().count)
            Bag(item: Item(weight: 1), count: 1).retire()
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("4", "0"))
    }

    @Test(arguments: modes)
    func `a local or a parameter named as a field shadows it, and 'self' still reaches the field`(mode: [String]) {
        let declarations = """
            struct E(var hp: Int) {
                func f(_ hp: Int) -> Int {
                    let total = hp + self.hp
                    return total
                }
                func g() -> Int {
                    let hp = 100
                    return hp + self.hp
                }
            }
            """
        #expect(output(of: "let e = E(hp: 1)\nprint(e.f(10))\nprint(e.g())", beside: declarations, mode: mode)
            == printing("11", "101"))
    }

    @Test(arguments: modes)
    func `a bare call in a method chooses among methods, static functions and the program's, nearest first`(
        mode: [String],
    ) {
        let declarations = """
            func scale(_ x: Bool) -> Int {
                _ = x
                return 100
            }
            func pick(_ x: Int) -> Int { x + 3 }
            func near(_ x: Int) -> Int { x + 30 }
            struct S(var v: Int) {
                func scale(_ x: Int) -> Int { x * 2 }
                func pick(_ x: Int) -> Int { x + 1 }
                static func pick(_ x: Int) -> Int { x + 2 }
                static func near(_ x: Int) -> Int { x + 20 }
                mutating func bump() { v += 1 }
                func print(_ x: Int) -> Int { x + v }
                func run() -> Int { scale(1) + scale(true) + pick(0) + near(0) }
                mutating func twice() -> Int {
                    bump()
                    takeHit()
                    return print(1)
                }
                mutating func takeHit() { v += 10 }
                func show() { print(true) }
            }
            """
        let body = "var s = S(v: 0)\nprint(s.run())\nprint(s.twice())\ns.show()"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("123", "12", "true"))
    }

    @Test(arguments: modes)
    func `a static function and a method of one name and signature are each reached their own way`(
        mode: [String],
    ) {
        let declarations = """
            struct S(var v: Int) {
                static func make() -> Int { 1 }
                func make() -> Int { 2 }
                func viaBareName() -> Int { make() }
            }
            """
        let body = "let s = S(v: 0)\nprint(S.make())\nprint(s.make())\nprint(s.viaBareName())"
        #expect(output(of: body, beside: declarations, mode: mode) == printing("1", "2", "2"))
    }
}

struct ReceiverTests {
    @Test(arguments: modes)
    func `a plain method borrows locals, parameters, a 'ref let', and their fields and elements, which stay usable`(
        mode: [String],
    ) {
        let declarations = enemy + "\n" + """
            struct World(var boss: Enemy, var enemies: [2 of Enemy])
            func viaRef(_ e: &Enemy, _ w: &World) {
                print(e.isAlive() && w.boss.isAlive() && w.enemies[0].isAlive())
                print(e.hp + w.boss.hp + w.enemies[0].hp)
            }
            func viaMutable(_ e: mutable &Enemy, _ w: mutable &World) {
                print(e.isAlive() && w.boss.isAlive() && w.enemies[1].isAlive())
                print(e.hp + w.boss.hp + w.enemies[1].hp)
            }
            func viaOwned(_ e: Enemy) -> Bool {
                let alive = e.isAlive()
                _ = consume e
                return alive
            }
            """
        let body = """
            let a = Enemy.grunt()
            var b = Enemy.grunt()
            ref let r = &a
            var w = World(boss: Enemy.boss(hp: 1), enemies: [Enemy.grunt(), Enemy(hp: 0, armor: 0)])
            print(a.isAlive() && b.isAlive() && r.isAlive())
            print(w.boss.isAlive())
            print(w.enemies[1].isAlive())
            viaRef(a, w)
            viaMutable(mutable b, mutable w)
            print(viaOwned(Enemy.grunt()))
            print(a.isAlive())
            print(r.hp + b.hp)
            """
        #expect(output(of: body, beside: declarations, mode: mode)
            == printing("true", "true", "false", "true", "21", "false", "11", "true", "true", "20"))
    }

    @Test(arguments: modes)
    func `a plain method is called on a field and an element of a 'let', a 'ref let' and an owning parameter`(
        mode: [String],
    ) {
        let declarations = enemy + "\n" + """
            struct World(var boss: Enemy, var enemies: [2 of Enemy])
            func viaOwned(_ w: World) -> Bool {
                let alive = w.boss.isAlive() && w.enemies[0].isAlive()
                _ = consume w
                return alive
            }
            """
        let body = """
            let w = World(boss: Enemy.boss(hp: 1), enemies: [Enemy.grunt(), Enemy(hp: 0, armor: 0)])
            ref let r = &w
            print(w.boss.isAlive() && w.enemies[0].isAlive())
            print(r.boss.isAlive() && r.enemies[1].isAlive())
            print(viaOwned(World(boss: Enemy.grunt(), enemies: [Enemy.grunt(), Enemy.grunt()])))
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("true", "false", "true"))
    }

    @Test(arguments: modes)
    func `a 'mutating' method changes an owning parameter, and a 'var' field and an element of one`(mode: [String]) {
        let declarations = enemy + "\n" + """
            struct World(var boss: Enemy, var enemies: [2 of Enemy])
            func hitOwned(_ e: Enemy) -> Int {
                e.takeHit(4)
                return e.hp
            }
            func hitWorld(_ w: World) {
                w.boss.takeHit(4)
                w.enemies[1].takeHit(3)
                print(w.boss.hp)
                print(w.enemies[0].hp)
                print(w.enemies[1].hp)
            }
            """
        let body = """
            print(hitOwned(Enemy.grunt()))
            hitWorld(World(boss: Enemy.grunt(), enemies: [Enemy.grunt(), Enemy.grunt()]))
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("6", "6", "10", "7"))
    }

    @Test(arguments: modes)
    func `a 'mutating' method changes a local, a parameter, and a 'var' field and an element of either`(
        mode: [String],
    ) {
        let declarations = enemy + "\n" + """
            struct World(var boss: Enemy, var enemies: [2 of Enemy])
            func hit(_ e: mutable &Enemy, _ w: mutable &World) {
                e.takeHit(1)
                w.boss.takeHit(1)
                w.enemies[0].takeHit(1)
            }
            func hitOwned(_ e: Enemy) -> Int {
                var held = consume e
                held.takeHit(4)
                return held.hp
            }
            """
        let body = """
            var e = Enemy.grunt()
            var w = World(boss: Enemy.boss(hp: 100), enemies: [Enemy.grunt(), Enemy.grunt()])
            e.takeHit(2)
            w.boss.takeHit(5)
            let i: UInt = 1
            w.enemies[i].takeHit(3)
            hit(mutable e, mutable w)
            print(e.hp)
            print(w.boss.hp)
            print(w.enemies[0].hp)
            print(w.enemies[1].hp)
            print(hitOwned(Enemy.grunt()))
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("7", "94", "9", "7", "6"))
    }

    @Test(arguments: modes)
    func `a method on a pointer's pointee or element reads and changes the value the pointer points to`(
        mode: [String],
    ) {
        let body = """
            var enemies = [Enemy.grunt(), Enemy.grunt()]
            let p = unsafe ptr(to: mutable enemies[0])
            unsafe p.pointee.takeHit(5)
            unsafe p[1].takeHit(10)
            print(unsafe p.pointee.isAlive())
            print(enemies[0].hp)
            print(enemies[1].isAlive())
            """
        #expect(output(of: body, mode: mode) == printing("true", "5", "false"))
    }

    @Test(arguments: modes)
    func `a 'consuming' method takes a local, a parameter, and a field of either`(mode: [String]) {
        let declarations = enemy + "\n" + """
            struct World(var boss: Enemy, var other: Enemy)
            func lootOwned(_ e: Enemy) -> Int { e.loot() }
            func lootBoss(_ w: World) -> Int { w.boss.loot() }
            """
        let body = """
            let e = Enemy.grunt()
            print(e.loot())
            print(lootOwned(Enemy.grunt()))
            let w = World(boss: Enemy.boss(hp: 20), other: Enemy.grunt())
            print(w.boss.loot())
            print(lootBoss(World(boss: Enemy.boss(hp: 30), other: Enemy.grunt())))
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("11", "11", "25", "35"))
    }

    @Test(arguments: modes)
    func `a temporary, a copy and a call's result are receivers of plain and 'consuming' methods`(
        mode: [String],
    ) {
        let body = """
            let boss = Enemy.boss(hp: 40)
            print(makeEnemy().isAlive())
            print(makeEnemy().loot())
            print((copy boss).loot())
            print(boss.hp)
            print(Enemy.grunt().isAlive())
            """
        #expect(output(of: body, mode: mode) == printing("true", "9", "45", "40", "true"))
    }

    @Test(arguments: modes)
    func `the receiver is worked out first, and its borrow begins with the call, after the arguments are read`(
        mode: [String],
    ) {
        let declarations = enemy + "\n" + """
            func tick(_ count: mutable &Int) -> Int {
                count += 1
                return count
            }
            """
        // The receiver's index takes the first tick, so `enemies[0]` takes the second tick's 2 as its damage.
        let body = """
            var boss = Enemy.boss(hp: 30)
            boss.takeHit(boss.hp - 10)
            print(boss.hp)
            var count = 0
            var enemies = [Enemy.grunt(), Enemy.grunt()]
            enemies[UInt(tick(mutable count)) - 1].takeHit(tick(mutable count))
            print(enemies[0].hp)
            print(enemies[1].hp)
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing("10", "8", "10"))
    }
}
