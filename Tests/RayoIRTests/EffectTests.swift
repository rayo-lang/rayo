import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import RayoSource
import Testing

/// A statement of the IR a source lowers to, and the effects it has, each as `effectText(_:)` writes it.
struct StatementEffects: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `main` runs, after `program(running:)` declares what it may call. Its first line is line 6.
    let main: String
    /// The block of `main` that holds the statement the test reads.
    var block = 0
    /// How many statements of the block follow that one.
    var fromEnd = 0
    let effects: [String]
}

/// A terminator of the IR a source lowers to, and the effects it has, each as `effectText(_:)` writes it.
struct TerminatorEffects: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `main` runs, after `program(running:)` declares what it may call. Its first line is line 6.
    let main: String
    /// The function whose block ends in the terminator.
    var function = "main.main()"
    /// The block that ends in the terminator.
    var block = 0
    let effects: [String]
}

@Suite("What each statement and terminator does to places")
struct EffectTests {
    @Test func `access tables span sparse IDs and reflect only the body they were built from`() {
        // Capture the initial state before any access begins.
        let point = SourceCoordinate(line: 1, column: 1, offset: 0)
        let local = LocalID(index: 0)
        let access = Access(
            .read,
            to: Place(root: .local(local)),
            at: SourceLocation(point, point),
            isAddressed: true
        )
        var body = IRBody(
            locals: [.temporary(.bool)],
            blocks: [BasicBlock(statements: [], terminator: .return(nil))]
        )
        let empty = BodyAccesses(body)
        #expect(empty.capacity == 0)

        // Two accesses share the same storage, with a gap between their IDs.
        body.blocks[0].statements = [.begin(AccessID(index: 2), access), .begin(AccessID(index: 7), access)]
        let active = BodyAccesses(body)

        // Only the new snapshot sees the accesses and their shared local.
        #expect(active.capacity == 8)
        #expect(active[AccessID(index: 3)] == nil)
        #expect(active.addressedLocals == [local])
        var used: [LocalID] = []
        active.forEachLocal(usedBy: .end(AccessID(index: 7))) { used.append($0) }
        #expect(used == [local])
        #expect(empty.addressedLocals.isEmpty)
    }

    @Test(arguments: statementEffects)
    func `a statement's effects are what it does, in the order it does them`(statement: StatementEffects) throws {
        let statements = try mainBody(running: statement.main).blocks[statement.block].statements
        let read = try #require(statements.dropLast(statement.fromEnd).last)
        #expect(read.effects.map(effectText) == statement.effects)
    }

    @Test(arguments: terminatorEffects)
    func `a terminator's effects are what it does, in the order it does them`(terminator: TerminatorEffects) throws {
        let program = try lowered(program(running: terminator.main))
        let body = try program.body(of: terminator.function)
        #expect(body.blocks[terminator.block].terminator.effects.map(effectText) == terminator.effects)
    }

    @Test func `a walk of a block's effects takes each statement's in turn, then the terminator's`() throws {
        let body = try mainBody(running: """
            var a: [2 of Int] = .init(repeating: 0)
            let i: UInt = 1
            var x = 3
            a[i] = x
            bump(mutable x, 1)
            _ = a[0]
            """)
        var walked: [String] = []
        body.blocks[0].forEachEffect { walked.append(effectText($0)) }
        #expect(walked.suffix(9) == [
            "read %1 @9:7-9:8", "store %3 @9:7-9:8", "read %2 @9:12-9:13", "read %3 @9:5-9:9",
            "store %0[%3] @9:5-9:9", "begin a0 modify %2", "use a0", "read %0[0] @11:9-11:13", "exit",
        ])
    }

    @Test func `a destruction reads the flag that decides it, then destroys its place`() throws {
        // The ownership stage gives a destruction its flag.
        let body = try mainBody(running: "let t = Torch(id: 1)\n_ = t.id")
        let held = body.blocks[0].statements.compactMap { statement in
            if case .destroy(let destruction) = statement {
                destruction
            } else {
                nil
            }
        }
        var destruction = try #require(held.first)
        destruction.condition = .flagged(LocalID(index: 4))
        let effects = Statement.destroy(destruction).effects.map(effectText)
        #expect(effects == ["read %4 @6:9-6:10", "destroy %0"])
    }
}

/// A program that declares functions for `main` to call, and whose `main` runs `main`, from line 6, each line indented
/// by four spaces.
private func program(running main: String) -> String {
    let lines = main.split(separator: "\n", omittingEmptySubsequences: false).map { "    \($0)" }
    return """
    func show(_ n: &Int) {}
    func bump(_ n: mutable &Int, _ by: Int) { n += by }
    func nothing() {}
    func same(_ n: Int) -> Int { n }
    func main() {
    \(lines.joined(separator: "\n"))
    }
    struct Torch(let id: Int) { deinit { nothing() } }
    """
}

/// The body of `main` in a program whose `main` runs `main`.
private func mainBody(running main: String) throws -> IRBody {
    try lowered(program(running: main)).body(of: "main.main()")
}

private let statementEffects = [
    StatementEffects(
        testDescription: "a computation reads its operands in order, then stores its value",
        main: "var x = 1\nlet y = 2\nx = x + y\n_ = x",
        fromEnd: 1,
        effects: ["read %0 @8:9-8:10", "read %1 @8:13-8:14", "store %0 @8:5-8:6"],
    ),
    StatementEffects(
        testDescription: "a computation moves the operand it moves, then stores its value",
        main: "let x = 1\nlet y = consume x\n_ = y",
        fromEnd: 1,
        effects: ["move %0 @7:13-7:22", "store %1 @7:9-7:10"],
    ),
    StatementEffects(
        testDescription: "a computation that drops its value stores nothing",
        main: "let x = 1\n_ = x",
        effects: ["read %0 @7:9-7:10"],
    ),
    StatementEffects(
        testDescription: "an operand at an index a local holds reads that local first, where the source names it",
        main: "let a: [2 of Int] = .init(repeating: 0)\nlet i: UInt = 1\n_ = a[i]",
        effects: ["read %2 @8:9-8:13", "read %0[%2] @8:9-8:13"],
    ),
    StatementEffects(
        testDescription: "a store at an index a local holds reads that local after the operands, then stores",
        main: "var a: [2 of Int] = .init(repeating: 0)\nlet i: UInt = 1\nlet x = 3\na[i] = x\n_ = a[0]",
        fromEnd: 1,
        effects: ["read %2 @9:12-9:13", "read %3 @9:5-9:9", "store %0[%3] @9:5-9:9"],
    ),
    StatementEffects(
        testDescription: "a call uses the accesses it passes after it reads its operands, in any order of arguments",
        main: "var x = 1\nlet y = 2\nbump(mutable x, y)",
        effects: ["move %2 @8:21-8:22", "use a0"],
    ),
    StatementEffects(
        testDescription: "an access to a place at an index a local holds reads that local, then begins",
        main: "let a: [2 of Int] = .init(repeating: 0)\nlet i: UInt = 1\nshow(a[i])",
        fromEnd: 1,
        effects: ["read %2 @8:10-8:14", "begin a0 read %0[%2]"],
    ),
    StatementEffects(
        testDescription: "a dependence makes the value at its place depend on its access, and reads nothing",
        main: "let a: [2 of Int] = .init(repeating: 0)\nlet i: UInt = 1\nref let v = &a[i]\n_ = v",
        fromEnd: 1,
        effects: ["depend %2 on a0"],
    ),
    StatementEffects(
        testDescription: "a declaration declares its local",
        main: "let x = 1\n_ = x",
        fromEnd: 2,
        effects: ["declare %0"],
    ),
    // No target is both, so the `else` branch is the one taken, and the other marks what it reads.
    StatementEffects(
        testDescription: "a read on another target marks its local, and nothing more",
        main: """
            let x = 1
            static if target.platform == .macOS && target.platform == .linux { _ = x } else { _ = x }
            """,
        fromEnd: 1,
        effects: ["keep_in_use %0"],
    ),
    StatementEffects(
        testDescription: "a pass that ends on another target hands on what outlives it, but for what it assigns first",
        main: """
            var x = 1
            while true {
                static if target.platform == .macOS && target.platform == .linux { x = 2
                    break } else { _ = x }
            }
            """,
        block: 2,
        fromEnd: 1,
        effects: ["leave_on_other_target overwriting %0 handing on %0 destroying "],
    ),
    // A loop's first pass is block 1, and the code after the loop block 3.
    StatementEffects(
        testDescription: "a loop's next element moves out at the counter, which passes it before the name is stored",
        main: "for n in [1, 2] { _ = n }",
        block: 1,
        fromEnd: 1,
        effects: ["read %2 @6:9-6:10", "move_next %0[%2] @6:9-6:10", "store %2 @6:9-6:10", "store %1 @6:9-6:10"],
    ),
    StatementEffects(
        testDescription: "a loop's next element moves out where no name takes it",
        main: "for _ in [1, 2] {}",
        block: 1,
        effects: ["read %1 @6:14-6:20", "move_next %0[%1] @6:14-6:20", "store %1 @6:14-6:20"],
    ),
    StatementEffects(
        testDescription: "a drop reads the index of the first element left, then takes what the array still holds",
        main: "for _ in [1, 2] {}",
        block: 3,
        effects: ["read %1 @6:14-6:20", "move %0 @6:14-6:20"],
    ),
    StatementEffects(
        testDescription: "a destruction destroys what its place holds, and reads nothing",
        main: "let t = Torch(id: 1)\n_ = t.id",
        effects: ["destroy %0"],
    ),
    // The store follows, and then the ends of the old value, of the temporary that held the new one, and of the array.
    StatementEffects(
        testDescription: "a displacement reads the local at its place's index, then takes out what the place holds",
        main: """
            var all = [Torch(id: 1), Torch(id: 2)]
            let i: UInt = 1
            all[i] = Torch(id: 3)
            _ = all[0].id
            """,
        fromEnd: 5,
        effects: ["read %4 @8:5-8:11", "displace %0[%4] into %6"],
    ),
]

private let terminatorEffects = [
    TerminatorEffects(
        testDescription: "a jump does nothing to places",
        main: "var i = 0\nwhile i < 3 { i += 1 }",
        effects: [],
    ),
    TerminatorEffects(
        testDescription: "a branch reads its condition",
        main: "let b = true\nif b { nothing() }",
        effects: ["read %0 @7:8-7:9"],
    ),
    TerminatorEffects(
        testDescription: "a return reads its result, then leaves the function",
        main: "_ = same(1)",
        function: "main.same(_: Int)",
        effects: ["read %0 @4:30-4:31", "exit"],
    ),
    TerminatorEffects(testDescription: "a return without a result leaves the function", main: "", effects: ["exit"]),
    TerminatorEffects(
        testDescription: "a block no path reaches does nothing",
        main: "_ = same(1)",
        function: "main.same(_: Int)",
        block: 1,
        effects: [],
    ),
]

/// `effect` as a test writes it: what it does, then the place, local or access it does it to, and, for a read, a move
/// or a store, where the source names the place, as in `read %2[%1] @1:3-1:8`.
private func effectText(_ effect: consuming Effect) -> String {
    switch effect {
    case .read(let place, let range):
        "read \(placeText(place)) \(range.dumpText)"
    case .move(let place, let range):
        "move \(placeText(place)) \(range.dumpText)"
    case .moveNext(let place, let range):
        "move_next \(placeText(place)) \(range.dumpText)"
    case .store(let destination):
        "store \(placeText(destination.place)) \(destination.range.dumpText)"
    case .begin(let id, let access):
        "begin a\(id.index) \(access.kind.rawValue) \(placeText(access.place))"
    case .use(let id):
        "use a\(id.index)"
    case .end(let id):
        "end a\(id.index)"
    case .depend(let place, let id):
        "depend \(placeText(place)) on a\(id.index)"
    case .declare(let local):
        "declare %\(local.index)"
    case .retire(let local):
        "retire %\(local.index)"
    case .exit:
        "exit"
    case .keepInUse(let local):
        "keep_in_use %\(local.index)"
    case .leaveOnOtherTarget(let path):
        "leave_on_other_target overwriting \(placesText(path.overwritten)) "
            + "handing on \(placesText(path.handedOn)) destroying \(placesText(path.destroyed))"
    case .destroy(let place):
        "destroy \(placeText(place))"
    case .displace(let place, let temporary):
        "displace \(placeText(place)) into %\(temporary.index)"
    }
}

/// Each of `places` as `placeText(_:)` writes it, with commas between them.
private func placesText(_ places: borrowing [Place]) -> String {
    places.map { placeText($0) }.joined(separator: ", ")
}

/// `place` as the IR's text writes it, such as `%1.0[%4]`, or `*%2.1` at the address `%2` holds.
private func placeText(_ place: borrowing Place) -> String {
    // Describe the root.
    let root = switch place.root {
    case .local(let local):
        "%\(local.index)"
    case .pointee(let holder),
        .referent(let holder):
        "*%\(holder.index)"
    }

    // Describe the steps from it to the place.
    let steps = place.steps.map { step in
        switch step {
        case .field(let index):
            ".\(index)"
        case .discriminant:
            ".discriminant"
        case .payload(let variant, let index):
            ".\(variant.name)[\(index)]"
        case .element(let index):
            "[\(index)]"
        case .elementAt(let local):
            "[%\(local.index)]"
        }
    }

    // Put the steps after the root.
    return root + steps.joined()
}
