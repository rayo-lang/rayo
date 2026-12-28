import RayoCheckedModule
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

@Suite("What each function may do through pointers")
struct PointerEffectsTests {
    @Test func `a C function may change a place, and keeps an address only where it takes or returns a pointer`()
        throws {
        let source = """
            extern(c) func tick()
            extern(c) func abs(_ x: CInt) -> CInt
            extern(c) func stash(_ p: *Int)
            extern(c) func stashed() -> *Int
            """
        try expectEffects(in: source, changing: ["tick", "abs", "stash", "stashed"], keeping: ["stash", "stashed"])
    }

    @Test(arguments: [
        ("p.pointee = 1", "Int"), ("p.pointee += 1", "Int"), ("p.pointee.b = 1", "Pair"), ("p[1] = 1", "Int"),
        ("set(mutable p.pointee)", "Int"), ("p.pointee.clear()", "Pair"),
        ("for n in mutable p.pointee { n = 1 }", "[2 of Int]"),
        ("when mutable p.pointee {\n.some(n) { n = 1 }\n.none {}\n}", "Maybe"),
        ("if true { p.pointee = 1 }", "Int"), ("while false { p.pointee = 1 }", "Int"),
        ("for i in 0..<2 where i > 0 { p.pointee = i }", "Int"),
        ("_ = [if true {\np.pointee = 1\n0\n} else { 0 }]", "Int"),
    ])
    func `a function whose code changes a place at a pointer may change one`(
        statement: String,
        pointee: String,
    ) throws {
        let source = """
            struct Pair(var a: Int, var b: Int) {
                mutating func clear() { a = 0 }
            }
            enum Maybe { case some(Int), none }
            func set(_ x: mutable &Int) { x = 1 }
            func f(_ p: *\(pointee)) {
                unsafe {
                    \(statement)
                }
            }
            """
        try expectEffects(in: source, changing: ["f"], keeping: [])
    }

    @Test func `a function that only reads through its pointers, or computes with them, does neither`() throws {
        let source = """
            func read(_ p: *Int) -> Int { unsafe p.pointee }
            func next(_ p: *Int, _ x: mutable &Int) -> *Int {
                x = 1
                return unsafe p.advanced(by: 1)
            }
            func show(_ x: &Int) {}
            func lendsPointee(_ p: *Int) { show(unsafe p.pointee) }
            """
        try expectEffects(in: source, changing: [], keeping: [])
    }

    @Test(arguments: [
        "ptr(to: e)", "ptr(to: mutable e.a)", "ptr(to: all[0])", "ptr(to: o)", "ptr(to: if o.a > 0 { &e } else { &o })",
        "{ ref let r = &e.a\nptr(to: r) }",
        "{ let own = 1\nwhen mutable m {\n.some(n) { ptr(to: mutable n) }\n.none { ptr(to: own) }\n} }",
    ])
    func `a function that takes the address of a place it is lent may keep it`(address: String) throws {
        let source = """
            struct Pair(var a: Int, var b: Int)
            enum Maybe { case some(Int), none }
            func f(_ e: mutable &Pair, _ m: mutable &Maybe, _ all: &[2 of Int], _ o: Pair) {
                _ = o.a
                _ = unsafe \(address)
            }
            """
        try expectEffects(in: source, changing: [], keeping: ["f"])
    }

    @Test func `a function that takes the address of its own local, or of a pointee, keeps no lent address`() throws {
        let source = """
            extern(c) func stash(_ p: *Int)
            func own(_ e: &Int) {
                var x = e
                unsafe stash(ptr(to: mutable x))
            }
            func pointee(_ e: &Int, _ p: *Int) {
                unsafe stash(ptr(to: p.pointee))
            }
            """
        try expectEffects(in: source, changing: ["stash", "own", "pointee"], keeping: ["stash"])
    }

    @Test func `what a function may do reaches every function that calls it, however far away`() throws {
        // `lendsOwn` lends `keep` a local of its own, so nothing its own caller lent it is kept.
        let source = """
            extern(c) func tick()
            func first() -> Int { second() }
            func second() -> Int { third() + 1 }
            func third() -> Int {
                unsafe tick()
                return 0
            }
            func keep(_ x: &Int) { _ = unsafe ptr(to: x) }
            func lends(_ x: &Int) { lendsOn(x) }
            func lendsOn(_ x: &Int) { keep(x) }
            func lendsOwn(_ x: &Int) {
                let y = x
                keep(y)
            }
            func neither(_ x: &Int) -> Int { x + 1 }
            func callsNeither(_ x: &Int) -> Int { neither(x) }
            """
        try expectEffects(
            in: source,
            changing: ["tick", "first", "second", "third"],
            keeping: ["keep", "lends", "lendsOn"],
        )
    }

    @Test func `functions that call each other do what any of them may`() throws {
        let source = """
            extern(c) func tick()
            func even(_ n: Int, _ x: &Int) { if n > 0 { odd(n - 1, x) } }
            func odd(_ n: Int, _ x: &Int) {
                if n > 0 {
                    even(n - 1, x)
                } else {
                    _ = unsafe ptr(to: x)
                    unsafe tick()
                }
            }
            func ping(_ n: Int, _ x: &Int) { if n > 0 { pong(n - 1, x) } }
            func pong(_ n: Int, _ x: &Int) { if n > 0 { ping(n - 1, x) } }
            """
        try expectEffects(in: source, changing: ["tick", "even", "odd"], keeping: ["even", "odd"])
    }

    @Test func `a method does what its body may, and keeps the address of its receiver as of any argument`() throws {
        let source = """
            extern(c) func tick()
            struct Pair(var a: Int, var b: Int) {
                func address() -> *Int { unsafe ptr(to: a) }
                mutating func advance() { unsafe tick() }
                func sum() -> Int { a + b }
                static func make() -> Pair { Pair(a: 1, b: 2) }
            }
            func lends(_ p: &Pair) { _ = p.address() }
            func advances(_ p: mutable &Pair) { p.advance() }
            func sums(_ p: &Pair) -> Int { p.sum() + Pair.make().b }
            """
        try expectEffects(in: source, changing: ["tick", "advance", "advances"], keeping: ["address", "lends"])
    }

    @Test func `the prelude's functions are asked as the program's own are`() throws {
        let prelude = """
            extern(c) func put(_ x: Int)
            func print(_ x: Int) { unsafe put(x) }
            func keep(_ x: &Int) -> *Int { unsafe ptr(to: x) }
            func same(_ x: Int) -> Int { x }
            """
        let source = """
            func shows() { print(1) }
            func keeps(_ x: &Int) { _ = keep(x) }
            func neither() -> Int { same(1) }
            """
        try expectEffects(in: source, seeing: prelude, changing: ["put", "print", "shows"], keeping: ["keep", "keeps"])
    }

    @Test func `a function that destroys a value does what the value's 'deinit's may`() throws {
        // The 'deinit' of `Dark` follows no pointer, and nothing destroys what a pointer leads to.
        let source = """
            extern(c) func tick()
            struct Torch(let id: Int) { deinit { unsafe tick() } }
            struct Lamp(let torch: Torch)
            struct Dark(let id: Int) { deinit {} }
            func takes(_ torch: Torch) { consume torch }
            func holds() {
                let lamps = [Lamp(torch: Torch(id: 1))]
                _ = lamps[0].torch.id
            }
            func drops() { _ = Lamp(torch: Torch(id: 1)).torch.id }
            func calls() { holds() }
            func dark(_ dark: Dark) { consume dark }
            func points(_ torch: *Torch) -> Int { unsafe torch.pointee.id }
            """
        try expectEffects(
            in: source,
            changing: ["tick", "deinit", "Torch", "Lamp", "takes", "holds", "drops", "calls"],
            keeping: [],
        )
    }

    @Test func `a function that only borrows a value destroys none, and so may do nothing its 'deinit' does`() throws {
        let source = """
            extern(c) func tick()
            struct Torch(var id: Int) {
                func isLit() -> Bool { id > 0 }
                deinit { unsafe tick() }
            }
            struct Lamp(var torch: Torch)
            func peek(_ lamp: &Lamp) -> Bool { lamp.torch.isLit() }
            func names(_ torch: &Torch) -> Int {
                ref let named = &torch
                return named.id
            }
            func dim(_ torch: mutable &Torch) { torch.id = 0 }
            """
        try expectEffects(in: source, changing: ["tick", "deinit", "Torch", "Lamp"], keeping: [])
    }

    @Test func `a call that makes a value does what the value's 'deinit's may, since its statement destroys it`()
        throws {
        let source = """
            extern(c) func tick()
            struct Torch(let id: Int) { deinit { unsafe tick() } }
            enum Slot { case full(Torch), empty }
            func lit(_ n: Int) -> Int { if Torch(id: n).id > 0 { 1 } else { 2 } }
            """
        try expectEffects(in: source, changing: ["tick", "deinit", "Torch", "full", "empty", "lit"], keeping: [])

        // One whose 'deinit' follows no pointer does nothing.
        let dark = """
            struct Dark(let id: Int) { deinit {} }
            enum Slot { case full(Dark), empty }
            func make() -> Slot { .full(Dark(id: 1)) }
            """
        try expectEffects(in: dark, changing: [], keeping: [])
    }

    @Test func `a function may keep the address of an argument that it destroys where the argument's 'deinit's may`()
        throws {
        // `Pin` keeps the address of its field.
        let source = """
            struct Pin(let id: Int) { deinit { _ = unsafe ptr(to: id) } }
            struct Board(let pin: Pin)
            struct Bare(let id: Int) { deinit {} }
            func takes(_ n: mutable &Int, _ lent: &Pin, _ pin: Pin, _ boards: [2 of Board], _ bare: Bare) {}
            func replaces(_ pin: mutable &Pin) { pin = Pin(id: 2) }
            func keeps(_ n: &Int, _ bare: Bare) { _ = unsafe ptr(to: n) }
            """
        let (program, effects) = try checkedEffects(of: source)
        func keeping(by name: String) throws -> [Bool] {
            let id = try #require(program.functions.ids.first { program.functions[$0].ownName == name })
            return program.functions[id].parameters.map {
                effects.mayKeepAddress(passing: $0, to: .function(id), among: program.types)
            }
        }
        #expect(try keeping(by: "takes") == [false, false, true, true, false])
        #expect(try keeping(by: "replaces") == [false])
        #expect(try keeping(by: "keeps") == [true, true])

        // What it destroys says nothing of the places lent to it.
        try expectEffects(in: source, changing: [], keeping: ["deinit", "keeps"])
    }

    @Test func `destroying a value of a type may do what any 'deinit' it runs may`() throws {
        // A `Frame` has a `deinit` of its own around that of its `Pin`.
        let source = """
            extern(c) func tick()
            struct Pin(let id: Int) { deinit { _ = unsafe ptr(to: id) } }
            struct Bell(let id: Int) { deinit { unsafe tick() } }
            struct Frame(let pin: Pin) { deinit {} }
            enum Slot { case full(Frame, Bell), empty }
            struct Bare(let id: Int) { deinit {} }
            func pin(_ value: Pin) { consume value }
            func bell(_ value: Bell) { consume value }
            func frame(_ value: Frame) { consume value }
            func slot(_ value: Slot) { consume value }
            func bells(_ value: [2 of [1 of Bell]]) { consume value }
            func bare(_ value: Bare) { consume value }
            func number(_ value: Int) { _ = value }
            """
        let (program, effects) = try checkedEffects(of: source)

        // Ask about the type of each function's parameter.
        func destroying(_ name: String) throws -> CallPointers {
            let id = try #require(program.functions.ids.first { program.functions[$0].ownName == name })
            return effects.destroying(program.functions[id].parameters[0].type, among: program.types)
        }
        #expect(try destroying("pin") == CallPointers(mayChangePointees: false, mayKeepLentAddresses: true))
        #expect(try destroying("bell") == CallPointers(mayChangePointees: true, mayKeepLentAddresses: false))
        #expect(try destroying("frame") == CallPointers(mayChangePointees: false, mayKeepLentAddresses: true))
        #expect(try destroying("slot") == CallPointers(mayChangePointees: true, mayKeepLentAddresses: true))
        #expect(try destroying("bells") == CallPointers(mayChangePointees: true, mayKeepLentAddresses: false))
        #expect(try destroying("bare") == .none)
        #expect(try destroying("number") == .none)
    }

    @Test func `a function whose body can't be asked may do both, and so may its callers`() throws {
        // `broken` fails to check, so the program holds no body for it.
        let source = """
            func broken(_ x: &Int) { let flag: Bool = 1 }
            func lends(_ x: &Int) { broken(x) }
            func calls() {
                let y = 1
                broken(y)
            }
            func apart() {}
            """
        try expectEffects(
            in: source,
            changing: ["broken", "lends", "calls"],
            keeping: ["broken", "lends"],
            reportingErrors: true,
        )
    }
}

/// Checks `source`, which must have no errors and sees nothing of std, and gives its program and what each function of
/// it may do.
private func checkedEffects(of source: borrowing String) throws -> (program: CheckedModule, effects: PointerEffects) {
    let (program, errors) = Checker.check(
        .init([parseSource(copy source).file]),
        seeing: .init([parseSource("").file], named: .std),
        for: .host,
    )
    try #require(errors.isEmpty, "\(errors.map(\.description))")
    return (program, PointerEffects(of: program))
}

/// Checks `source`, which sees `prelude` in place of std's, and expects the functions that may change a place through
/// a pointer to be those named `changing`, and those that may keep a lent address to be those named `keeping`.
private func expectEffects(
    in source: borrowing String,
    seeing prelude: borrowing String = "",
    changing: Set<String>,
    keeping: Set<String>,
    reportingErrors: Bool = false,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    // Check the source, which has errors only where the test says so.
    let (file, syntaxErrors) = parseSource(copy source)
    try #require(syntaxErrors.isEmpty, "\(syntaxErrors)", sourceLocation: sourceLocation)
    let (program, errors) = Checker.check(
        .init([file]),
        seeing: .init([parseSource(copy prelude).file], named: .std),
        for: .host,
    )
    try #require(errors.isEmpty != reportingErrors, "\(errors.map(\.description))", sourceLocation: sourceLocation)

    // Name the functions that may do each.
    let effects = PointerEffects(of: program)
    let functions = program.functions
    let written = functions.ids.map { (name: functions[$0].ownName, pointers: effects[.function($0)]) }
    let mayChange = Set(written.filter(\.pointers.mayChangePointees).map(\.name))
    let mayKeep = Set(written.filter(\.pointers.mayKeepLentAddresses).map(\.name))
    #expect(mayChange == changing, sourceLocation: sourceLocation)
    #expect(mayKeep == keeping, sourceLocation: sourceLocation)
}
