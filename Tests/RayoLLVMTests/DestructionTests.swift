@testable import RayoLLVM
import Testing

/// Types whose values print an `id` as they are destroyed, beside functions that make, take and read them.
private let declarations = """

    struct Torch(let id: Int) {
        deinit { print(id) }
        func isLit() -> Bool { id > 0 }
        func next() -> Torch { Torch(id: id + 1) }
    }
    struct Pair(var a: Torch, var b: Torch)
    struct Hero(let id: Int, var torch: Torch) { deinit { print(id) } }
    enum Slot { case full(Torch, Torch), one(Torch), empty }
    func makeTorch(_ id: Int) -> Torch { Torch(id: id) }
    func makePair(_ a: Int, _ b: Int) -> Pair { Pair(a: Torch(id: a), b: Torch(id: b)) }
    func makeHero(_ id: Int, _ torch: Int) -> Hero { Hero(id: id, torch: Torch(id: torch)) }
    func take(_ t: Torch) { consume t }
    """

/// What the program whose `main` runs `body` prints, where a debug and a release build must print the same, as one
/// line. A program that destroys a value prints the value's `id`.
private func printed(_ body: String, adding more: String = "") throws -> String {
    let source = "func main() {\n\(body)\n}\n\(more)\(declarations)"
    let debug = try run(source)
    #expect(try run(source, in: .release) == debug)
    #expect(debug.panic == nil)
    return debug.printed.split(separator: "\n").joined(separator: " ")
}

struct `Destroying what a scope holds` {
    @Test(arguments: [
        // A local goes at its scope's end, last declared first, and not after its last use.
        ("let a = makeTorch(1)\nlet b = makeTorch(2)\nprint(a.id * 10 + b.id * 10)\nprint(100)", "30 100 2 1"),
        // So it does in every block.
        ("if true {\nlet a = makeTorch(1)\nprint(a.id * 10)\n}\nprint(100)", "10 1 100"),
        ("unsafe {\nlet a = makeTorch(1)\nprint(a.id * 10)\n}\nprint(100)", "10 1 100"),
        ("when Slot.empty {\n.empty {\nlet a = makeTorch(1)\nprint(a.id * 10)\n}\nelse {}\n}\nprint(100)", "10 1 100"),
        ("var n = 0\nwhile n < 2 {\nn += 1\nlet a = makeTorch(n)\nprint(a.id * 10)\n}\nprint(100)", "10 1 20 2 100"),
        ("for n in 1...2 {\nlet a = makeTorch(n)\nprint(a.id * 10)\n}\nprint(100)", "10 1 20 2 100"),
        // A `let` with no value goes only where a path gave it one.
        ("for n in 1...2 {\nlet a: Torch\nif n == 2 {\na = makeTorch(n)\nprint(a.id * 10)\n}\nprint(100)\n}",
         "100 20 100 2"),
        // A value that moved on is no longer the scope's.
        ("let a = makeTorch(1)\nlet b = consume a\nprint(b.id * 10)", "10 1"),
        ("let a = makeTorch(1)\ntake(consume a)\nprint(100)", "1 100"),
    ])
    func `destroys each of its locals once, as it ends`(body: String, expected: String) throws {
        let output = try printed(body)
        #expect(output == expected)
    }

    @Test(arguments: [
        ("break", "1 2 11 100 0"), ("continue", "1 2 11 2 2 21 100 0"), ("return", "1 2 11 0"),
    ])
    func `destroys the locals of every scope that a jump leaves, and none declared after it`(
        jump: String,
        expected: String,
    ) throws {
        // Each pass prints its number, and the outer torch goes last.
        let body = """
            let outer = makeTorch(0)
            for n in 1...2 {
                print(n)
                let a = makeTorch(n * 10 + 1)
                if n < 3 {
                    let b = makeTorch(2)
                    if b.isLit() { \(jump) }
                }
                let c = makeTorch(9)
                print(a.id + c.id)
            }
            print(100 + outer.id)
            """
        let output = try printed(body)
        #expect(output == expected)
    }

    @Test func `destroys what a function owns after its locals, the last parameter first`() throws {
        let more = """
            func f(_ a: Torch, _ b: &Torch, _ c: Torch) {
                let d = makeTorch(4)
                print((a.id + b.id + c.id + d.id) * 10)
            }
            struct Lamp(var torch: Torch, let id: Int) {
                consuming func hang(_ t: Torch) {
                    let u = makeTorch(5)
                    print((t.id + u.id + id) * 10)
                }
            }
            """
        #expect(try printed("let b = makeTorch(2)\nf(makeTorch(1), b, makeTorch(3))\nprint(50)", adding: more)
            == "100 4 3 1 50 2")
        #expect(try printed("Lamp(torch: makeTorch(1), id: 7).hang(makeTorch(2))", adding: more) == "140 5 2 1")
    }

    @Test func `destroys its locals after a 'return' works out its value, but for the one it returns`() throws {
        let more = """
            func sum() -> Int {
                let a = makeTorch(1)
                let b = makeTorch(2)
                return a.id + b.id
            }
            func second() -> Torch {
                let a = makeTorch(3)
                let b = makeTorch(4)
                if a.isLit() { return consume b }
                return consume a
            }
            func field() -> Torch {
                let p = makePair(5, 6)
                return consume p.a
            }
            """
        #expect(try printed("print(sum() * 10)", adding: more) == "2 1 30")
        #expect(try printed("let t = second()\nprint(t.id * 10)", adding: more) == "3 40 4")
        #expect(try printed("let t = field()\nprint(t.id * 10)", adding: more) == "6 50 5")
    }
}

struct `Destroying a statement's temporaries` {
    @Test(arguments: [
        ("print(makeTorch(1).isLit())\nprint(100)", "true 1 100"),
        ("print((makeTorch(1).id + makeTorch(2).id) * 10)", "30 2 1"),
        ("print(makeHero(1, 2).id * 10)", "10 1 2"),
        // One made from another goes first.
        ("print(makeTorch(1).next().next().id * 10)", "30 3 2 1"),
        ("print((makeTorch(1).next().id + makeTorch(5).next().id) * 10)", "80 6 5 2 1"),
        // A statement that names what it drops destroys it there.
        ("let a = makeTorch(1)\nconsume a\nprint(100)", "1 100"),
        ("let a = makeTorch(1)\n_ = consume a\nprint(100)", "1 100"),
        ("_ = makeTorch(1)\nprint(100)", "1 100"),
        ("let a = makeTorch(1)\nif true { consume a } else { print(5) }\nprint(100)", "1 100"),
        // A condition ends its own, each time it is asked.
        ("if makeTorch(1).isLit() { print(100) }", "1 100"),
        ("var n = 0\nwhile makeTorch(n).id < 1 {\nn += 1\nprint(100)\n}", "0 100 1"),
        ("for n in 0..<2 where makeTorch(n).isLit() { print(100 + n) }", "0 1 101"),
        ("when Slot.empty {\n.empty where makeTorch(1).isLit() { print(100) }\nelse {}\n}", "1 100"),
        // One that only some paths make goes only there.
        ("for n in 0..<2 { print(n > 0 && makeTorch(n).isLit()) }", "false true 1"),
        ("for n in 0..<2 { print(n > 0 || makeTorch(n).isLit()) }", "false 0 true"),
        ("for n in 0..<2 { print(if n > 0 { makeTorch(n).id * 10 } else { 5 }) }", "5 1 10"),
        // One in the expression that a block ends in goes with the block, before the block's locals, whatever takes the
        // block's value.
        ("let n = if true {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n} else { 0 }\nprint(n * 100)", "2 1 200"),
        ("_ = if true {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n} else { 0 }", "2 1"),
        ("print((if true {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n} else { 0 }) * 100)", "2 1 200"),
        ("let n = unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n}\nprint(n * 100)", "2 1 200"),
        ("_ = unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n}", "2 1"),
        ("print(unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n} * 100)", "2 1 200"),
        ("let n = when Slot.empty {\n.empty {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).id\n}\nelse { 0 }\n}\n"
            + "print(n * 100)", "2 1 200"),
        // The value that the block gives stays.
        ("print((if true { makeTorch(1).next() } else { makeTorch(5) }).id * 10)", "1 20 2"),
        ("print((unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).next()\n}).id * 10)", "2 1 30 3"),
        ("take(unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).next()\n})\nprint(100)", "2 1 3 100"),
        ("take(if true { makeTorch(1).next() } else { makeTorch(5) })\nprint(100)", "1 2 100"),
        ("let t = if true { makePair(1, 2).a } else { makeTorch(5) }\nprint(t.id * 10)", "2 10 1"),
        ("take(if true { makePair(1, 2).a } else { makeTorch(5) })\nprint(100)", "2 1 100"),
        // `unsafe` around one expression makes no block of its own.
        ("print(unsafe makeTorch(1).id * 10)\nprint(100)", "10 1 100"),
        ("print((unsafe { makeTorch(1).id }) * 10)\nprint(100)", "10 1 100"),
        ("print((unsafe makePair(1, 2).a).isLit())\nprint(100)", "true 2 1 100"),
        // Taking a part leaves the others.
        ("take(makePair(1, 2).a)\nprint(100)", "1 2 100"),
        ("let a = makePair(1, 2).b\nprint(a.id * 10)", "1 20 2"),
    ])
    func `ends each where its full statement ends`(body: String, expected: String) throws {
        let output = try printed(body)
        #expect(output == expected)
    }

    @Test(arguments: [
        ("_ = unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1)\n}", "1 2 100"),
        ("_ = if true {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1)\n} else { makeTorch(5) }", "1 2 100"),
        ("_ = if false { makeTorch(5) } else {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1)\n}", "1 2 100"),
        ("_ = when Slot.empty {\n.empty {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1)\n}\nelse { makeTorch(5) }\n}",
         "1 2 100"),
        // The name that an arm gives a part of its subject is a local of the arm.
        ("_ = when Slot.one(makeTorch(1)) {\n.one(t) { makeTorch(t.id + 1) }\nelse { makeTorch(5) }\n}", "1 2 100"),
        // The temporaries that the value is made from still go with the block.
        ("_ = unsafe {\nlet h = makeTorch(1)\nmakeTorch(h.id + 1).next()\n}", "2 1 3 100"),
        // A local that the block gives up is the block's value.
        ("_ = unsafe {\nlet g = makeTorch(1)\nlet h = makeTorch(g.id + 1)\nconsume h\n}", "1 2 100"),
        // The value goes on through each block around it.
        ("_ = unsafe {\nlet g = makeTorch(1)\nif true {\nlet h = makeTorch(g.id + 1)\nmakeTorch(h.id + 1)\n} "
            + "else { makeTorch(5) }\n}", "2 1 3 100"),
        // Only the path that makes the value has it to destroy.
        ("for n in 1...2 {\n_ = if n == 1 { continue } else {\nlet h = makeTorch(n)\nmakeTorch(h.id + 1)\n}\n}",
         "2 3 100"),
    ])
    func `ends the value of a block that '_ =' drops after the block's locals`(body: String, expected: String) throws {
        #expect(try printed("\(body)\nprint(100)") == expected)
    }

    @Test(arguments: [
        ("if true {\nlet h = makeTorch(1)\n_ = makeTorch(h.id + 1)\n}", "2 1 100"),
        ("if true {\nlet h = makeTorch(1)\nprint(makeTorch(h.id + 1).id * 10)\n}", "20 2 1 100"),
        ("when Slot.empty {\n.empty {\nlet h = makeTorch(1)\n_ = makeTorch(h.id + 1)\n}\nelse {}\n}", "2 1 100"),
        ("when Slot.empty {\n.empty {\nlet h = makeTorch(1)\nprint(makeTorch(h.id + 1).id * 10)\n}\nelse {}\n}",
         "20 2 1 100"),
        // A `consume` that ends a block drops its value there, where no `_ =` takes it from the block.
        ("unsafe {\nlet a = makeTorch(2)\nlet h = makeTorch(1)\nprint(h.id * 10)\nconsume a\n}", "10 2 1 100"),
        ("if true {\nlet a = makeTorch(2)\nlet h = makeTorch(1)\nprint(h.id * 10)\nconsume a\n}", "10 2 1 100"),
        ("when Slot.empty {\n.empty {\nlet a = makeTorch(2)\nlet h = makeTorch(1)\nprint(h.id * 10)\nconsume a\n}\n"
            + "else {}\n}", "10 2 1 100"),
    ])
    func `ends what the last statement of a block drops before the block's locals`(
        body: String,
        expected: String,
    ) throws {
        #expect(try printed("\(body)\nprint(100)") == expected)
    }

    @Test func `ends those that a match only works its subject out from before the arm's body`() throws {
        let more = """
            enum Side { case left, right }
            struct Post(var torch: Torch) {
                func side() -> Side { if torch.isLit() { .left } else { .right } }
            }
            """
        let body = "when Post(torch: makeTorch(1)).side() {\n.left { print(100) }\n.right {}\n}\nprint(200)"
        #expect(try printed(body, adding: more) == "1 100 200")
    }

    @Test(arguments: [
        ("take(unsafe { let t = makeTorch(n); consume t })", "1 100 2 100"),
        ("let h = Hero(id: 9, torch: unsafe { let t = makeTorch(n); consume t })\nprint(h.id * 10)",
         "90 100 9 1 90 100 9 2"),
        ("take(unsafe { let p = makePair(n, 5); consume p.a })", "5 1 100 5 2 100"),
        ("take(unsafe { let t = makeTorch(n); unsafe { consume t } })", "1 100 2 100"),
        // Only the branch that runs takes the local.
        ("take(unsafe { let t = makeTorch(n); if n == 1 { consume t } else { makeTorch(7) } })", "1 100 2 7 100"),
        ("take(unsafe { let t = makeTorch(n); when side(n) { .left { consume t } .right { makeTorch(7) } } })",
         "1 100 2 7 100"),
        ("let u = makeTorch(3)\nboth(unsafe { let t = makeTorch(n); if n < 2 { consume t } else { consume u } }, u.id)",
         "40 1 100 3 2 60 3 100"),
    ])
    func `ends a block's locals before a call, but for the value it takes from them`(
        statements: String,
        expected: String,
    ) throws {
        let more = """
            enum Side { case left, right }
            func side(_ n: Int) -> Side { if n == 1 { .left } else { .right } }
            func both(_ t: Torch, _ n: Int) { print((t.id + n) * 10) }
            """
        let output = try printed("for n in 1...2 {\n\(statements)\nprint(100)\n}", adding: more)
        #expect(output == expected)
    }

    @Test func `keeps what a match or a loop borrows until it ends`() throws {
        let more = """
            func makeSlot() -> Slot { .one(makeTorch(1)) }
            func makeAll() -> [2 of Torch] { [makeTorch(1), makeTorch(2)] }
            """
        #expect(try printed("when &makeSlot() {\n.one(t) { print(t.id * 10) }\nelse {}\n}\nprint(100)", adding: more)
            == "10 1 100")
        #expect(try printed("for t in &makeAll() { print(t.id * 10) }\nprint(100)", adding: more) == "10 20 2 1 100")
    }

    @Test(arguments: [
        // The 'deinit' runs on the value with every part that the names refer to.
        ("when makeRack(5).slot { .one(t) { print(t.id * 10) } else {} }\nprint(100)", "10 5 3 2 1 100"),
        ("when unsafe { makeRack(5).slot } { .one(t) { print(t.id * 10) } else {} }\nprint(100)", "10 5 3 2 1 100"),
        ("for t in makeRack(5).row { print(t.id * 10) }\nprint(100)", "20 30 5 3 2 1 100"),
        ("for t in makeRack(5).row {\nprint(t.id * 10)\nbreak\n}\nprint(100)", "20 5 3 2 1 100"),
        // An array keeps its elements too.
        ("when makeSlots()[0] { .one(t) { print(t.id * 10) } else {} }\nprint(100)", "10 2 1 100"),
        // So does the value that a branch gives, a part of a temporary of its own among them.
        ("when (if true { makeShelf(5).rack } else { makeRack(6) }).slot { .one(t) { print(t.id * 10) } else {} }\n"
            + "print(100)", "10 5 3 2 1 100"),
        ("when (if false { makeShelf(5).rack } else { makeRack(6) }).slot { .one(t) { print(t.id * 10) } else {} }\n"
            + "print(100)", "10 6 3 2 1 100"),
    ])
    func `keeps a temporary whole while a match or a loop names parts that it can't give up`(
        body: String,
        expected: String,
    ) throws {
        let more = """
            struct Rack(let id: Int, var slot: Slot, var row: [2 of Torch]) { deinit { print(id) } }
            func makeRack(_ id: Int) -> Rack {
                Rack(id: id, slot: .one(makeTorch(1)), row: [makeTorch(2), makeTorch(3)])
            }
            struct Shelf(var rack: Rack)
            func makeShelf(_ id: Int) -> Shelf { Shelf(rack: makeRack(id)) }
            func makeSlots() -> [2 of Slot] { [.one(makeTorch(1)), .one(makeTorch(2))] }
            """
        let output = try printed(body, adding: more)
        #expect(output == expected)
    }

    @Test(arguments: [
        ("[unsafe {\nprint(100)\nconsume a\n}]", "100 10 1"),
        ("[unsafe {\nprint(100)\nmakePair(a.id + 3, 5).a\n}]", "100 5 40 4 1"),
        ("[unsafe {\nprint(100)\nif a.id == 1 { consume a } else { makeTorch(3) }\n}]", "100 10 1"),
        ("[unsafe {\nprint(100)\nunsafe {\nprint(200)\nconsume a\n}\n}]", "100 200 10 1"),
        ("[unsafe {\nprint(100)\nunsafe {\nprint(200)\nmakePair(a.id + 3, 5).a\n}\n}]", "100 200 5 40 4 1"),
    ])
    func `an array takes the value that a block moves out of a place, once the block's temporaries are gone`(
        array: String,
        expected: String,
    ) throws {
        #expect(try printed("let a = makeTorch(1)\nlet r = \(array)\nprint(r[0].id * 10)") == expected)
    }

    @Test func `a part that a block copies leaves its temporary, though another path finds it in a place`() throws {
        let body = """
            let a = makePair(1, 2)
            let n = unsafe {
                let h = makeTorch(3)
                (if h.id == 0 { a } else { makePair(h.id + 1, 5) }).a.id
            }
            print(n * 10)
            """
        #expect(try printed(body) == "5 4 3 40 2 1")
    }

    @Test(arguments: [
        ("take((if n == 1 { makeCamp(n).pair } else { makeCamp(7).pair }).a)", "21 1 11 100 27 7 17 100"),
        ("take((unsafe { print(50); makeCamp(n).pair }).a)", "50 21 1 11 100 50 22 2 12 100"),
        ("take((unsafe makeCamp(n).pair).a)", "1 21 11 100 2 22 12 100"),
        ("let t = (if n == 1 { makeCamp(n).pair } else { makeCamp(7).pair }).b\nprint(t.id * 10)",
         "21 1 110 100 11 27 7 170 100 17"),
        ("print((if n == 1 { makeCamp(n).pair } else { makeCamp(7).pair }).b.id * 10)",
         "21 110 11 1 100 27 170 17 7 100"),
        // Only the branch that gives a part of its own temporary gives it up.
        ("print((if n == 1 { makeCamp(n).pair } else { kept }).b.id * 10)", "21 110 11 1 100 50 100"),
        ("for t in (if n == 1 { makeCamp(n).row } else { makeCamp(7).row }) { print(t.id * 10) }",
         "11 1 210 21 100 17 7 270 27 100"),
    ])
    func `gives the code after a block a part of the block's own temporary, whose other parts it destroys`(
        statement: String,
        expected: String,
    ) throws {
        let more = """
            struct Camp(var pair: Pair, var row: [1 of Torch])
            func makeCamp(_ n: Int) -> Camp { Camp(pair: makePair(n, n + 10), row: [makeTorch(n + 20)]) }
            """
        let body = "let kept = makePair(4, 5)\nfor n in 1...2 {\n\(statement)\nprint(100)\n}\nprint(kept.a.id * 10)"
        #expect(try printed(body, adding: more) == "\(expected) 40 5 4")
    }

    // Each path hands the part on: a branch that lends what it lies in lends the part too, and one that makes it gives
    // the part up, before the rest goes with the block whose last expression reads the part.
    @Test(arguments: [
        ("(if n == 1 { (if n == 2 { kept } else { makePair(n, 7) }).a } else { kept.b }).id * 10",
         "7 10 1 100 50 100"),
        ("(if n > 0 { (if n == 1 { kept } else { makePair(n, 7) }).b } else { makeTorch(9) }).isLit()",
         "true 100 2 true 7 100"),
        // The arms of a 'when' are branches too.
        ("(if n > 0 { (when side(n) { .left { makePair(n, 7) } .right { kept } }).b } else { kept.a }).id * 10",
         "1 70 7 100 50 100"),
        ("(when side(n) { .left { (if n == 1 { makePair(n, 7) } else { kept }).a } .right { kept.b } }).id * 10",
         "7 10 1 100 50 100"),
        // A part of a part goes on through each block, which ends the rest of what it lies in.
        ("(if true { (if true { (if n < 2 { camp } else { makeCamp(n) }).pair } else { kept }).a } else { kept.b }).id",
         "8 100 22 12 2 2 100"),
        ("(if n > 0 { (unsafe { (if n < 2 { camp } else { makeCamp(n) }).pair }).a } else { kept.b }).id",
         "8 100 22 12 2 2 100"),
        ("(unsafe { (if n < 2 { kept } else { makePair(n, 7) }).b }).isLit()", "true 100 true 7 2 100"),
        ("(if n > 0 { (unsafe (if n < 2 { camp } else { makeCamp(n) }).pair).a } else { kept.b }).id",
         "8 100 22 12 2 2 100"),
        ("(if n > 0 { if n > 0 { (if n == 1 { camp } else { makeCamp(n) }).pair } else { kept } } else { kept }).a.id",
         "8 100 22 2 12 2 100"),
    ])
    func `gives the code after a block a part of what one path makes and another path lends`(
        value: String,
        expected: String,
    ) throws {
        let more = """
            struct Camp(var pair: Pair, var row: [1 of Torch])
            func makeCamp(_ n: Int) -> Camp { Camp(pair: makePair(n, n + 10), row: [makeTorch(n + 20)]) }
            enum Side { case left, right }
            func side(_ n: Int) -> Side { if n == 1 { .left } else { .right } }
            """
        let kept = "let kept = makePair(4, 5)\nlet camp = makeCamp(8)"
        let body = "\(kept)\nfor n in 1...2 {\nprint(\(value))\nprint(100)\n}\nprint(camp.pair.a.id * 10)"
        #expect(try printed(body, adding: more) == "\(expected) 80 28 18 8 5 4")
    }

    // The locals of the branch that makes the value go first, then the rest of the value, then the block's own locals.
    @Test(arguments: [("", "9 7 8 10 1 100 8 40 100"), ("print(60)", "60 9 7 8 10 1 100 60 8 40 100")])
    func `ends the rest of what one path makes with the block that gives a part of it`(
        inner: String,
        expected: String,
    ) throws {
        let body = """
            let kept = makePair(4, 5)
            for n in 1...2 {
                print((unsafe {
                    let h = makeTorch(8)
                    _ = h.id
                    unsafe {
                        \(inner)
                        (if n == 2 { kept } else {
                            let g = makeTorch(9)
                            makePair(g.id - 9 + n, 7)
                        }).a
                    }
                }).id * 10)
                print(100)
            }
            """
        #expect(try printed(body) == "\(expected) 5 4")
    }

    @Test func `reads an operand before a 'deinit' that a later operand runs changes it`() throws {
        let more = "struct Reset(let place: *Int) { deinit { unsafe { place.pointee = 0 } } }"
        let body = """
            var n = 5
            unsafe {
                let p = ptr(to: mutable n)
                print(p.pointee + (if Reset(place: p).place.pointee > 0 { 10 } else { 20 }))
            }
            print(n)
            """
        #expect(try printed(body, adding: more) == "15 0")
    }
}

struct `Destroying the old value of a place` {
    @Test(arguments: [
        ("var a = makeTorch(1)\nprint(a.id * 10)\na = makeTorch(2)\nprint(a.id * 10)", "10 1 20 2"),
        ("var p = makePair(1, 2)\nprint((p.a.id + p.b.id) * 10)\np.a = makeTorch(3)\nprint(p.a.id * 10)",
         "30 1 30 2 3"),
        ("var p = makePair(1, 2)\nprint(p.a.id * 10)\np = makePair(3, 4)\nprint(p.a.id * 10)", "10 2 1 30 4 3"),
        ("var all = [makeTorch(1), makeTorch(2)]\nlet i: UInt = 1\nall[i] = makeTorch(3)\nprint(all[i].id * 10)",
         "2 30 3 1"),
        ("var a = makeTorch(1)\nrelight(mutable a)\nprint(a.id * 10)", "1 50 5"),
        ("var a = makeTorch(1)\nunsafe {\nlet p = ptr(to: mutable a)\np.pointee = makeTorch(2)\n}\nprint(a.id * 10)",
         "1 20 2"),
        // A place that holds nothing has none.
        ("var a = makeTorch(1)\na = next(consume a)\nprint(a.id * 10)", "1 20 2"),
        ("for n in 1...2 {\nvar a = makeTorch(n)\nif n == 1 { take(consume a) }\na = makeTorch(n + 10)\n_ = a.id\n}",
         "1 11 2 12"),
        ("var all = [makeTorch(1), makeTorch(2)]\nfor t in mutable all { t = makeTorch(t.id + 2) }\nprint(100)",
         "1 2 100 4 3"),
    ])
    func `runs after the new value is stored`(body: String, expected: String) throws {
        let more = """
            func relight(_ t: mutable &Torch) { t = makeTorch(5) }
            func next(_ t: Torch) -> Torch { makeTorch(t.id + 1) }
            """
        let output = try printed(body, adding: more)
        #expect(output == expected)
    }

    @Test(arguments: [
        ("var w = Watch(id: 1, home: p)", "w"),
        ("var c = Clock(n: 5, watch: Watch(id: 1, home: p))", "c.watch"),
        ("var all = [Watch(id: 1, home: p)]", "all[0]"),
        ("var w = Watch(id: 1, home: p)\nlet q = unsafe ptr(to: mutable w)", "q.pointee"),
    ])
    func `finds the new value in the place`(declaration: String, place: String) throws {
        // The old value's `deinit` reads the `id` in the place through a pointer to it.
        let more = """
            struct Watch(var id: Int, var home: *Int) {
                deinit { print(unsafe home.pointee) }
            }
            struct Clock(var n: Int, var watch: Watch)
            """
        let body = """
            var other = 0
            let p = unsafe ptr(to: mutable other)
            \(declaration)
            unsafe {
                \(place).home = ptr(to: mutable \(place).id)
                \(place) = Watch(id: 2, home: \(place).home)
                print(\(place).id * 10)
            }
            """
        #expect(try printed(body, adding: more) == "2 20 2")
    }
}

struct `Destroying the parts of a value` {
    @Test(arguments: [
        ("let h = makeHero(1, 2)\nprint(h.id * 10)", "10 1 2"),
        ("let s = Slot.full(makeTorch(1), makeTorch(2))\nprint(isEmpty(s))", "false 2 1"),
        ("let s = Slot.empty\nprint(isEmpty(s))", "true"),
        ("let all = [[makeTorch(1), makeTorch(2)], [makeTorch(3), makeTorch(4)]]\nprint(all[0][0].id * 10)",
         "10 4 3 2 1"),
        ("let n: [0 of Torch] = []\nprint(n.count)", "0"),
        // What is left once a part moved out goes on its own.
        ("let p = makePair(1, 2)\ntake(consume p.a)\nprint(100)", "1 100 2"),
        ("var p = makePair(1, 2)\ntake(consume p.a)\np.a = makeTorch(3)\nprint(p.a.id * 10)", "1 30 2 3"),
        // On some paths only.
        ("for n in 0..<2 {\nlet a = makeTorch(n)\nif n == 0 { take(consume a) }\nprint(100)\n}", "0 100 100 1"),
        ("for n in 0..<2 {\nlet p = makePair(n, 5)\nif n == 0 { take(consume p.b) }\nprint(100)\n}", "5 100 0 100 5 1"),
        ("for n in 0..<2 {\nlet p = makePair(1, 2)\ntake(if n == 0 { consume p.a } else { consume p.b })\nprint(50)\n}",
         "1 50 2 2 50 1"),
        ("let a = makeTorch(1)\nwhile true {\ntake(consume a)\nbreak\n}\nprint(100)", "1 100"),
    ])
    func `runs its own 'deinit' first, then its parts', last declared first`(body: String, expected: String) throws {
        let more = "func isEmpty(_ s: &Slot) -> Bool { when &s { .empty { true } else { false } } }"
        let output = try printed(body, adding: more)
        #expect(output == expected)
    }

    @Test func `leaves to be destroyed what a 'deinit' doesn't take out of its value, wherever it returns`() throws {
        let more = """
            struct Box(let id: Int, var a: Torch, var b: Torch, var c: Torch) {
                deinit {
                    print(id)
                    if id == 1 { return }
                    var taken = consume b
                    taken = makeTorch(taken.id + 100)
                    take(consume a)
                    print(taken.id * 10)
                }
            }
            func makeBox(_ id: Int) -> Box { Box(id: id, a: makeTorch(10), b: makeTorch(11), c: makeTorch(12)) }
            """
        #expect(try printed("_ = makeBox(1)", adding: more) == "1 12 11 10")
        #expect(try printed("_ = makeBox(2)", adding: more) == "2 11 10 1110 111 12")
    }

    @Test func `destroys once a part that is all its 'deinit' names`() throws {
        let more = "struct Holder(var torch: Torch) { deinit { consume torch } }"
        #expect(try printed("_ = Holder(torch: makeTorch(1))\nprint(100)", adding: more) == "1 100")
    }

    @Test func `runs the 'deinit' of a consuming method's 'self' as it ends, with the fields as it left them`() throws {
        let more = """
            struct Door(let id: Int, var isOpen: Bool) {
                consuming func close() {
                    print(id * 10)
                    isOpen = false
                }
                consuming func drop() {
                    consume self
                    print(100)
                }
                deinit { print(if isOpen { id } else { 0 - id }) }
            }
            """
        #expect(try printed("Door(id: 1, isOpen: true).close()\nprint(100)", adding: more) == "10 -1 100")
        #expect(try printed("let d = Door(id: 2, isOpen: true)\nd.drop()", adding: more) == "2 100")
    }

    @Test func `finds what the 'deinit' of a part destroyed before it stored in it through a pointer`() throws {
        let more = """
            struct Reset(let place: *Int) { deinit { unsafe { place.pointee = 7 } } }
            struct Both(var count: Count, var reset: Reset)
            struct Owner(var count: Count, var reset: Reset) { deinit { print(0) } }
            enum Either { case both(Count, Reset), none }
            struct Count(var id: Int) { deinit { print(id) } }
            """
        let whole = { (type: String) in """
            var n = 0
            var b = unsafe \(type)(count: Count(id: 1), reset: Reset(place: ptr(to: mutable n)))
            unsafe { b.reset = Reset(place: ptr(to: mutable b.count.id)) }
            print(b.count.id * 10)
            """
        }
        let either = """
            var n = 0
            var e = unsafe Either.both(Count(id: 1), Reset(place: ptr(to: mutable n)))
            when mutable e {
                .both(c, r) {
                    unsafe { r = Reset(place: ptr(to: mutable c.id)) }
                    print(c.id * 10)
                }
                .none {}
            }
            """
        #expect(try printed(whole("Both"), adding: more) == "10 7")
        #expect(try printed(whole("Owner"), adding: more) == "10 0 7")
        #expect(try printed(either, adding: more) == "10 7")
    }

    @Test(arguments: [
        // A value of two scalars, one too large for registers, an enum's payload, and a part of another value.
        ("Small(id: 1, home: p)", "v.home = ptr(to: mutable v.id)", "true"),
        ("Large(id: 1, home: p, more: [1, 2, 3])", "v.home = ptr(to: mutable v.id)", "true"),
        ("Cell.full(1, p)", "when mutable v { .full(id, home) { home = ptr(to: mutable id) } .none {} }", "true"),
        ("Couple(first: Small(id: 1, home: p), second: Small(id: 2, home: p))", """
            v.first.home = ptr(to: mutable v.first.id)
            v.second.home = ptr(to: mutable v.second.id)
            """, "true true"),
    ])
    func `runs a 'deinit' on the value where it lies`(value: String, settle: String, expected: String) throws {
        // Each value keeps the address of its own `id`, and its `deinit` compares that with the one it finds.
        let more = """
            struct Small(var id: Int, var home: *Int) { deinit { print(unsafe ptr(to: id) == home) } }
            struct Large(var id: Int, var home: *Int, var more: [3 of Int]) {
                deinit { print(unsafe ptr(to: id) == home) }
            }
            enum Cell {
                case full(Int, *Int), none
                deinit { when &self { .full(id, home) { print(unsafe ptr(to: id) == copy home) } .none {} } }
            }
            struct Couple(var first: Small, var second: Small)
            """
        let body = """
            var n = 0
            let p = unsafe ptr(to: mutable n)
            var v = \(value)
            unsafe {
                \(settle)
            }
            """
        #expect(try printed(body, adding: more) == expected)
    }

    @Test func `destroys values that take no memory, and ones too large for registers`() throws {
        // An empty value counts, and a large one is passed by its address.
        let more = """
            struct Mark { deinit { print(7) } }
            struct Crate(let all: [20 of Int], var torch: Torch) { deinit { print(all[19]) } }
            func makeCrate(_ n: Int) -> Crate { Crate(all: .init(repeating: n), torch: makeTorch(n + 1)) }
            func keep(_ c: Crate) -> Int { c.all[0] * 10 }
            func give(_ c: Crate) -> Crate { consume c }
            """
        #expect(try printed("let marks = [Mark(), Mark()]\nconsume marks\nprint(100)", adding: more) == "7 7 100")
        #expect(try printed("let m = Mark()\nif true { consume m }\nprint(100)", adding: more) == "7 100")
        #expect(try printed("let c = makeCrate(1)\nprint(keep(consume c))\nprint(100)", adding: more) == "1 2 10 100")
        let assigning = "var c = makeCrate(1)\nc = give(consume c)\nprint(c.all[1] * 50)\nc = makeCrate(3)"
        #expect(try printed("\(assigning)\nprint(keep(consume c))", adding: more) == "50 1 2 3 4 30")
    }
}

/// An enum with a `deinit` whose body is `body`, and functions that make and read its values.
private func lamp(deinit body: String) -> String {
    """
    enum Lamp {
        case lit(Torch), dual(Torch, Torch), dark
        deinit {
            \(body)
        }
        func count() -> Int { when &self { .lit { 1 } .dual { 2 } .dark { 0 } } }
    }
    func lit(_ id: Int) -> Lamp { .lit(makeTorch(id)) }
    func dual(_ a: Int, _ b: Int) -> Lamp { .dual(makeTorch(a), makeTorch(b)) }
    """
}

struct `Destroying an enum that declares a 'deinit'` {
    @Test(arguments: [
        ("lit(1)", "10 50 1"), ("dual(1, 2)", "20 50 2 1"), ("Lamp.dark", "0 50"),
    ])
    func `runs it whichever case the value holds, and then destroys that case's payload`(
        value: String,
        expected: String,
    ) throws {
        let more = lamp(deinit: "print(50)")
        #expect(try printed("let e = \(value)\nprint(e.count() * 10)", adding: more) == expected)
        #expect(try printed("print(\(value).count() * 10)", adding: more) == expected)
    }

    @Test(arguments: [("lit(1)", "10 1 50"), ("dual(1, 2)", "10 1 50 2"), ("Lamp.dark", "70 50")])
    func `leaves the parts that its 'deinit' takes no name for until that ends`(
        value: String,
        expected: String,
    ) throws {
        // An `unsafe` around the subject changes nothing.
        for subject in ["consume self", "unsafe consume self", "(unsafe { consume self })"] {
            let more = lamp(deinit: """
                when \(subject) {
                    .lit(t) { print(t.id * 10) }
                    .dual(a, _) { print(a.id * 10) }
                    .dark { print(70) }
                }
                print(50)
                """)
            #expect(try printed("_ = \(value)", adding: more) == expected)
        }
    }

    @Test(arguments: [("lit(1)", "60 1"), ("lit(9)", "90 9"), ("dual(1, 2)", "60 2 1"), ("dual(9, 2)", "9 60 2")])
    func `leaves what only some of its paths take`(value: String, expected: String) throws {
        // An early return leaves what the arm before it took.
        let more = lamp(deinit: """
            when consume self {
                .lit(t) where t.id > 5 {
                    print(t.id * 10)
                    return
                }
                .dual(a, _) where a.id > 5 { take(consume a) }
                else {}
            }
            print(60)
            """)
        #expect(try printed("_ = \(value)", adding: more) == expected)
    }

    @Test(arguments: [
        ("pair(9, 2)", "90 9 50 3 2"), ("pair(1, 2)", "50 3 2 1"), ("Knot.one(makeTorch(4))", "50 3 4"),
    ])
    func `leaves what its paths take out of an enum inside it`(knot: String, expected: String) throws {
        let more = """
            enum Knot { case pair(Torch, Torch), one(Torch) }
            func pair(_ a: Int, _ b: Int) -> Knot { .pair(makeTorch(a), makeTorch(b)) }
            enum Net {
                case tied(Knot, Torch), loose
                deinit {
                    when consume self {
                        .tied(.pair(a, _), _) where a.id > 5 { print(a.id * 10) }
                        else {}
                    }
                    print(50)
                }
            }
            """
        #expect(try printed("_ = Net.tied(\(knot), makeTorch(3))", adding: more) == expected)
    }
}

struct `A match on a value whose 'deinit' needs it whole` {
    @Test(arguments: [
        // The names read their parts where they lie, and the whole value goes as the arm ends.
        ("lit(1)", ".lit(t) { print(t.id * 10) }", "10 50 1 100"),
        ("dual(1, 2)", ".dual(a, _) { print(a.id * 10) }", "10 50 2 1 100"),
        ("dual(1, 2)", ".lit(a), .dual(_, a) { print(a.id * 10) }", "20 50 2 1 100"),
        ("dual(1, 2)", ".lit(a), .dual(_, a) where a.isLit() { print(a.id * 10) }", "20 50 2 1 100"),
        ("lit(1)", ".lit(t) {\nlet u = makeTorch(3)\nprint((t.id + u.id) * 10)\n}", "40 3 50 1 100"),
        // So it does where only the guard reads a name.
        ("lit(1)", ".lit(t) where t.isLit() { print(5) }", "5 50 1 100"),
        // An arm that names no part leaves nothing to reach, so the value goes before its body.
        ("lit(1)", ".lit(_) { print(5) }", "50 1 5 100"),
        ("lit(1)", ".lit { print(5) }", "50 1 5 100"),
        ("Lamp.dark", ".dark { print(5) }", "50 5 100"),
        ("lit(1)", ".dark {}", "50 1 60 100"),
    ])
    func `keeps it until the arm ends, where a name of the arm stands for a part of it`(
        value: String,
        arm: String,
        expected: String,
    ) throws {
        let more = lamp(deinit: "print(50)")
        let rest = "\nelse { print(60) }\n}\nprint(100)"
        #expect(try printed("let e = \(value)\nwhen consume e {\n\(arm)\(rest)", adding: more) == expected)
        #expect(try printed("when \(value) {\n\(arm)\(rest)", adding: more) == expected)
    }

    @Test(arguments: [
        (".hung(.lit(t), other) { print(t.id * 10 + other.id * 10) }", "40 3 50 1 100"),
        // Nothing on the way to `other` needs the hook whole.
        (".hung(_, other) {\ntake(consume other)\nprint(5)\n}", "50 1 3 5 100"),
        (".hung(.lit(_), other) {\ntake(consume other)\nprint(5)\n}", "50 1 3 5 100"),
        (".hung(l, _) { print(l.count() * 10) }", "3 10 50 1 100"),
    ])
    func `keeps the enum around it too`(arm: String, expected: String) throws {
        let more = """
            enum Hook { case hung(Lamp, Torch), bare }
            \(lamp(deinit: "print(50)"))
            """
        let body = "let h = Hook.hung(lit(1), makeTorch(3))\nwhen consume h {\n\(arm)\nelse {}\n}\nprint(100)"
        #expect(try printed(body, adding: more) == expected)
    }

    @Test func `destroys it on each way out of the arm, and leaves its place free`() throws {
        let more = lamp(deinit: "print(50)")
        let leaving = """
            for n in 1...2 {
                let e = lit(n)
                when consume e {
                    .lit(t) {
                        if t.id == 1 { continue }
                        return
                    }
                    else {}
                }
                print(60)
            }
            """
        #expect(try printed(leaving, adding: more) == "50 1 50 2")

        // The arm gives the place another value while it holds the first.
        let filling = """
            var e = lit(1)
            when consume e {
                .lit(t) {
                    e = lit(2)
                    print(t.id * 10)
                }
                else { e = .dark }
            }
            print(e.count() * 100)
            """
        #expect(try printed(filling, adding: more) == "10 50 1 100 50 2")
    }

    @Test func `leaves it in 'self' in the 'deinit' of an enum around it`() throws {
        let more = """
            enum Hook {
                case hung(Lamp, Torch), bare
                deinit {
                    when consume self {
                        .hung(.lit(t), other) { print(t.id * 10 + other.id * 10) }
                        else {}
                    }
                    print(70)
                }
            }
            \(lamp(deinit: "print(50)"))
            """
        #expect(try printed("_ = Hook.hung(lit(1), makeTorch(3))", adding: more) == "40 70 3 50 1")
    }

    @Test(arguments: [
        ("house().lamp", "10 60 50 1 100"), ("[lit(1), lit(2)][0]", "10 50 2 50 1 100"),
    ])
    func `keeps the temporary around it, where it can't move out of that`(subject: String, expected: String) throws {
        let more = """
            struct House(var lamp: Lamp) { deinit { print(60) } }
            func house() -> House { House(lamp: lit(1)) }
            \(lamp(deinit: "print(50)"))
            """
        let body = "when \(subject) {\n.lit(t) { print(t.id * 10) }\nelse {}\n}\nprint(100)"
        #expect(try printed(body, adding: more) == expected)
    }
}

struct `Comparing an enum that declares a 'deinit' with a case` {
    @Test(arguments: [
        // The case that the source writes makes no value, on either side and with or without its type.
        ("let d = Door.shut", "d == .open", "2 100 50"),
        ("let d = Door.shut", ".shut == d", "1 100 50"),
        ("let d = Door.shut", "d != (Door.open)", "1 100 50"),
        ("", "Door.open == Door.shut", "2 100"),
        // So it is where the other cases hold a payload.
        ("let e = lit(1)", "e == .dark", "2 100 50 1"),
        ("let e = lit(1)", "Lamp.dark != e", "1 100 50 1"),
        // A value that the program makes for the comparison is destroyed after it.
        ("", "makeDoor() == .open", "50 1 100"),
        ("", ".shut != makeDoor()", "50 1 100"),
        ("", "lit(1) == .dark", "50 1 2 100"),
        ("", "Lamp.lit(makeTorch(1)) != .dark", "50 1 1 100"),
        ("let d = Door.shut", "d == makeDoor()", "50 2 100 50"),
    ])
    func `destroys only the values that the program makes`(
        values: String,
        comparison: String,
        expected: String,
    ) throws {
        let more = """
            enum Door {
                case open, shut
                deinit { print(50) }
            }
            func makeDoor() -> Door { .open }
            \(lamp(deinit: "print(50)"))
            """
        let body = "\(values)\nlet found = \(comparison)\nprint(if found { 1 } else { 2 })\nprint(100)"
        #expect(try printed(body, adding: more) == expected)
    }

    @Test(arguments: [
        ("lit(1)", "self == .dark", "60 1"), ("Lamp.dark", "self == .dark", "50"),
        ("lit(1)", "Lamp.dark != self", "50 1"), ("Lamp.dark", "Lamp.dark != self", "60"),
    ])
    func `lets its own 'deinit' ask which case it destroys`(
        value: String,
        comparison: String,
        expected: String,
    ) throws {
        let more = lamp(deinit: "print(if \(comparison) { 50 } else { 60 })")
        #expect(try printed("_ = \(value)", adding: more) == expected)
    }
}

struct `A panic while values are held` {
    @Test(arguments: [
        // No `deinit` of the code around the panic runs.
        ("let t = makeTorch(1)\nprint(10)\nprint(t.id / zero())", "10\n"),
        ("take(fail(makeTorch(1)))", ""),
        // Nor does any after a `deinit` that panics.
        ("let t = makeTorch(1)\n_ = Bomb(torch: makeTorch(2))\nprint(t.id)", "5\n"),
    ])
    func `runs no 'deinit' that hadn't run`(body: String, expected: String) throws {
        let source = """
            func main() {
                \(body)
            }
            func zero() -> Int { 0 }
            func fail(_ t: Torch) -> Torch {
                print(t.id / zero())
                return consume t
            }
            struct Bomb(var torch: Torch) {
                deinit {
                    print(5)
                    print(torch.id / zero())
                }
            }
            \(declarations)
            """
        for build in [Build.debug, .release] {
            let result = try run(source, in: build)
            #expect(result.printed == expected)
            #expect(result.panic != nil)
        }
    }
}

struct `Destroying what a loop or a match takes apart` {
    @Test(arguments: [
        ("", "print(t.id * 10)", "10 1 20 2 30 3 100"),
        ("", "if t.id == 1 { continue }\nprint(t.id * 10)", "1 20 2 30 3 100"),
        ("where t.id != 2", "print(t.id * 10)", "10 1 2 30 3 100"),
        ("", "if t.id == 1 { take(consume t) } else { print(100) }", "1 100 2 100 3 100"),
        // What is left goes last first, after the torch of the pass.
        ("", "if t.id == 1 { break }", "1 3 2 100"),
        ("", "if t.id == 2 { return }", "1 2 3"),
    ])
    func `destroys each element as its pass ends, and those left as the loop does`(
        clause: String,
        loopBody: String,
        expected: String,
    ) throws {
        let body = """
            let all = [makeTorch(1), makeTorch(2), makeTorch(3)]
            for t in consume all \(clause) { \(loopBody) }
            print(100)
            """
        let output = try printed(body)
        #expect(output == expected)
    }

    @Test func `destroys the elements that no name takes`() throws {
        let body = "let all = [makeTorch(1), makeTorch(2)]\nfor _ in consume all { print(100) }"
        #expect(try printed(body) == "100 1 100 2")
    }

    @Test(arguments: [
        // The parts that no name takes go before the body, and the named ones after it.
        (".full(a, _) { print(a.id * 10) }", "2 10 1 100"),
        (".full(_, _) { print(50) }", "2 1 50 100"),
        (".full { print(50) }", "2 1 50 100"),
        (".full(a, b) { print((a.id + b.id) * 10) }", "30 2 1 100"),
        (".full(a, b) {\ntake(consume a)\nprint(b.id * 10)\n}", "1 20 2 100"),
        // A name takes its part, though only the guard reads it.
        (".full(a, b) where a.isLit() && b.isLit() { print(50) }", "50 2 1 100"),
        (".one(a), .full(_, a) where a.isLit() { print(50) }", "1 50 2 100"),
        // A guard leaves the subject as it is.
        (".full(a, _) where a.id > 5 { print(a.id) }\n.full(_, b) where b.id > 0 { print(b.id * 10) }", "1 20 2 100"),
        // Patterns that name one part each leave the other.
        (".one(a), .full(_, a) { print(a.id * 10) }", "1 20 2 100"),
        (".one(a), .full(_, a) where a.id > 0 { print(a.id * 10) }", "1 20 2 100"),
        (".one(_) {}", "2 1 60 100"),
    ])
    func `destroys the parts that no name of an arm takes before its body, and the others after`(
        arm: String,
        expected: String,
    ) throws {
        let rest = "\nelse { print(60) }\n}\nprint(100)"
        #expect(try printed("let s = makeSlot()\nwhen consume s {\n\(arm)\(rest)", adding: makeSlot) == expected)
        #expect(try printed("when makeSlot() {\n\(arm)\(rest)", adding: makeSlot) == expected)
    }

    private let makeSlot = "func makeSlot() -> Slot { .full(makeTorch(1), makeTorch(2)) }"

    @Test func `destroys the subject where a guard leaves the function`() throws {
        let body = """
            when makeSlot() {
                .full(a, _) where if a.id > 0 { return } else { false } { print(a.id * 10) }
                else {}
            }
            print(100)
            """
        #expect(try printed(body, adding: makeSlot) == "2 1")
    }
}
