import RayoCheckedProgram
@testable import RayoIR
import RayoLoweringTestSupport
import Testing

// Checking refuses a source that changes a place code may only read, so no source lowers to IR that does. A test of
// such a change writes it into the IR of a source that doesn't.

/// IR that changes a place code may only read, and what the verifier says is wrong with it.
struct ReadOnlyChange: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// Writes the change into the body of `f`.
    let change: @Sendable (inout IRBody) throws -> Void
    let message: String
}

/// A source whose `f` changes a place code may change.
struct AllowedChange: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `f` runs after it reads `borrowed` and `owned`, which changes the place.
    let change: String
}

@Suite("Verifying that nothing changes a place code may only read")
struct ReadOnlyPlaceTests {
    @Test(arguments: readOnlyChanges, [IRStage.lowering, .ownership])
    func `a change of a place code may only read is a violation that names the local and what changes it`(
        change: ReadOnlyChange, stage: IRStage,
    ) throws {
        let program = try changingPoints(by: change.change)
        let violation = IRViolation(function: pointsFunction, message: change.message)
        #expect(IRVerifier.verify(program, from: stage) == violation)
    }

    @Test(arguments: readOnlyChanges)
    func `the rules the emitter takes as given refuse a change of a place code may only read`(
        change: ReadOnlyChange,
    ) throws {
        let program = try changingPoints(by: change.change)
        let violation = IRViolation(function: pointsFunction, message: change.message)
        #expect(IRVerifier.verifyEmitterRules(program) == violation)
    }

    @Test(arguments: allowedChanges)
    func `a change of a place code may change is no violation`(change: AllowedChange) throws {
        let program = try lowered("""
            struct Point(var x: Int, var y: Int)
            func bump(_ p: mutable &Point) {}
            func bumpInt(_ n: mutable &Int) {}
            func f(_ borrowed: &Point, _ owned: Point, _ changed: mutable &Point) {
                _ = borrowed.x + owned.x + owned.y
            \(change.change)
            }
            func main() {
                let a = Point(x: 1, y: 2)
                var c = Point(x: 1, y: 2)
                f(a, Point(x: 1, y: 2), mutable c)
                _ = c.x
            }
            """)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }
}

/// The name of the function whose body `changingPoints` changes.
private let pointsFunction = "main.f(_: &Point, _: Point, _: mutable &Point)"

/// The IR of a program whose `f` takes `Point`s in `%0`, `%1` and `%2`, and holds them in `%3` to `%5`, with `f`'s
/// body changed by `change`. A `Point` holds two Ints.
private func changingPoints(by change: (inout IRBody) throws -> Void) throws -> IRProgram {
    // `f` borrows `borrowed`, owns `owned` and may change `changed`, and holds `fixed` in a `let`, `view` in a
    // `ref let` and `free` in a `var`.
    var program = try lowered("""
        struct Point(var x: Int, var y: Int)
        func f(_ borrowed: &Point, _ owned: Point, _ changed: mutable &Point) {
            let fixed = Point(x: 1, y: 2)
            ref let view = &fixed
            var free = Point(x: borrowed.x, y: 0)
            free.y = view.y
            changed.x = owned.x + free.x + free.y
        }
        func main() {
            let a = Point(x: 1, y: 2)
            var c = Point(x: 1, y: 2)
            f(a, Point(x: 1, y: 2), mutable c)
            _ = c.x
        }
        """)
    try program.changeBody(of: pointsFunction, by: change)
    return program
}

/// The place of `body` that the local the source declares as `local` lies in, or its field at `field`.
private func place(of local: String, field: Int?, in body: IRBody) throws -> Place {
    Place(root: .local(try body.local(named: local)), steps: field.map { [.field($0)] } ?? [])
}

/// Writes, at the end of the first block, a store to `local`, or to its field at `field`: of `owned` to a `Point`, or
/// of 1 to a field.
private func store(to local: String, field: Int? = nil) -> @Sendable (inout IRBody) throws -> Void {
    { body in
        let owned = Operand.read(Place(root: .local(LocalID(index: 1))), at: nowhere)
        let value = field == nil ? owned : .constant(.integer(1, .int))
        let destination = Destination(try place(of: local, field: field, in: body), at: nowhere)
        let store = Statement.compute(destination: destination, value: .operand(value), range: nowhere)
        body.blocks[0].statements.append(store)
    }
}

/// Writes, at the end of the first block, the beginning of a modify access to `local`, or to its field at `field`.
private func modify(_ local: String, field: Int? = nil) -> @Sendable (inout IRBody) throws -> Void {
    { body in
        let access = Access(.modify, to: try place(of: local, field: field, in: body), at: nowhere)
        body.blocks[0].statements.append(.begin(AccessID(index: body.begunAccesses.count), access))
    }
}

/// Writes `change` into a block that no path reaches, which follows `f`'s first.
private func inABlockNoPathReaches(
    _ change: @escaping @Sendable (inout IRBody) throws -> Void,
) -> @Sendable (inout IRBody) throws -> Void {
    { body in
        var unreached = IRBody(locals: body.locals, blocks: [BasicBlock(statements: [], terminator: .return(nil))])
        try change(&unreached)
        body.blocks.insert(unreached.blocks[0], at: 1)
    }
}

private let borrowedParameter = "the parameter 'borrowed' of &Point, which may not change so"
private let fixedLet = "the let 'fixed', which may not change so"
private let viewReferenceLet = "the ref let 'view', which may not change so"

private let readOnlyChanges = [
    ReadOnlyChange(
        testDescription: "a store to a borrowed parameter",
        change: store(to: "borrowed"),
        message: "the IR stores to %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a borrowed parameter",
        change: store(to: "borrowed", field: 1),
        message: "the IR stores to part of %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a borrowed parameter",
        change: modify("borrowed"),
        message: "the IR begins a modify access to %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a borrowed parameter",
        change: modify("borrowed", field: 0),
        message: "the IR begins a modify access to part of %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a 'let'",
        change: store(to: "fixed", field: 0),
        message: "the IR stores to part of %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a 'let'",
        change: modify("fixed"),
        message: "the IR begins a modify access to %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a 'let'",
        change: modify("fixed", field: 1),
        message: "the IR begins a modify access to part of %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a 'ref let'",
        change: store(to: "view", field: 0),
        message: "the IR stores to part of %4, \(viewReferenceLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a 'ref let'",
        change: modify("view"),
        message: "the IR begins a modify access to %4, \(viewReferenceLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a 'ref let'",
        change: modify("view", field: 1),
        message: "the IR begins a modify access to part of %4, \(viewReferenceLet)",
    ),
    // Every block is checked, whether or not a path reaches it.
    ReadOnlyChange(
        testDescription: "a store to a borrowed parameter in a block no path reaches",
        change: inABlockNoPathReaches(store(to: "borrowed")),
        message: "the IR stores to %0, \(borrowedParameter)",
    ),
]

private let allowedChanges = [
    AllowedChange(
        testDescription: "a store that gives a 'let' its value",
        change: "let fixed = Point(x: 1, y: 2)\n_ = fixed.x + fixed.y",
    ),
    AllowedChange(
        testDescription: "a store that gives a 'ref let' its value",
        change: "ref let view = &borrowed\n_ = view.y",
    ),
    AllowedChange(
        testDescription: "a store to a 'var'",
        change: "var free: Point\nfree = Point(x: 1, y: 2)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a store to part of a 'var'",
        change: "var free = Point(x: 1, y: 2)\nfree.x = 3\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a modify access to a 'var'",
        change: "var free = Point(x: 1, y: 2)\nbump(mutable free)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a modify access to part of a 'var'",
        change: "var free = Point(x: 1, y: 2)\nbumpInt(mutable free.y)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a store to an owned parameter",
        change: "owned = Point(x: 1, y: 2)\n_ = owned.x + owned.y",
    ),
    AllowedChange(testDescription: "a store to part of an owned parameter", change: "owned.x = 1\n_ = owned.x"),
    AllowedChange(
        testDescription: "a modify access to an owned parameter",
        change: "bump(mutable owned)\n_ = owned.x + owned.y",
    ),
    AllowedChange(
        testDescription: "a modify access to part of an owned parameter",
        change: "bumpInt(mutable owned.y)\n_ = owned.y",
    ),
    AllowedChange(testDescription: "a store to a mutable parameter", change: "changed = Point(x: 1, y: 2)"),
    AllowedChange(testDescription: "a store to part of a mutable parameter", change: "changed.x = 1"),
    AllowedChange(testDescription: "a modify access to a mutable parameter", change: "bump(mutable changed)"),
    AllowedChange(
        testDescription: "a modify access to part of a mutable parameter",
        change: "bumpInt(mutable changed.y)",
    ),
    AllowedChange(testDescription: "a store to a temporary", change: "_ = Point(x: 3, y: 4).x"),
]
