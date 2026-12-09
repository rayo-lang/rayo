import RayoCheckedProgram
@testable import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR that changes a place code may only read, and what the verifier says is wrong with it. Checking refuses a source
/// that changes such a place, so the test writes the change into the IR of one that doesn't.
struct ReadOnlyChange: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// Writes the change into the body of `f`.
    let change: @Sendable (inout IRBody) throws -> Void
    let message: String
}

/// IR that changes a place code may change.
struct AllowedChange: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// Writes the change into the body of `f`.
    let change: @Sendable (inout IRBody) throws -> Void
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
        let program = try changingPoints(by: change.change)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }
}

/// The name of the function whose body `changingPoints` changes.
private let pointsFunction = "main.f(_: &Point, _: Point, _: mutable &Point)"

/// The IR of a program whose function `f` takes a `Point` that it borrows in `%0`, one it owns in `%1` and one it may
/// change in `%2`, and holds one in the `let` `%3`, the `ref let` `%4`, the `var` `%5` and a temporary, with its body
/// changed by `change`. A `Point` holds two Ints.
private func changingPoints(by change: (inout IRBody) throws -> Void) throws -> IRProgram {
    var program = try lowered("""
        struct Point(var x: Int, var y: Int)
        func f(_ borrowed: &Point, _ owned: Point, _ changed: mutable &Point) {
            let fixed = Point(x: 1, y: 2)
            ref let view = &fixed
            var free = Point(x: borrowed.x, y: 0)
            free.y = view.y
            changed.x = owned.x + free.x + free.y + Point(x: 3, y: 4).x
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

/// The local of `f` that a change names: one the source declares, by its name, or the temporary that holds a `Point`.
private enum PointLocal: Sendable {
    case named(String)
    case temporary

    /// The place of `body` that the local, or its field at `field` where there is one, lies in.
    func place(in body: IRBody, field: Int?) throws -> Place {
        let local = switch self {
        case .named(let name): try body.local(named: name)
        case .temporary: LocalID(index: try #require(body.locals.firstIndex { $0 == .temporary(point(of: body)) }))
        }
        return Place(root: .local(local), steps: field.map { [.field($0)] } ?? [])
    }

    /// The type `Point`, that of `f`'s first parameter.
    private func point(of body: IRBody) -> RayoType {
        body.locals[0].type
    }
}

/// Writes, at the end of the first block, a store to `local`, or to its field at `field`: of `owned` to a `Point`, or
/// of 1 to a field.
private func store(to local: PointLocal, field: Int? = nil) -> @Sendable (inout IRBody) throws -> Void {
    { body in
        let place = try local.place(in: body, field: field)
        let owned = Operand.read(Place(root: .local(LocalID(index: 1))), at: nowhere)
        let value = field == nil ? owned : .constant(.integer(1, .int))
        let destination = Destination(place, at: nowhere)
        let store = Statement.compute(destination: destination, value: .operand(value), range: nowhere)
        body.blocks[0].statements.append(store)
    }
}

/// Writes, at the end of the first block, the beginning of a modify access to `local`, or to its field at `field`.
private func modify(_ local: PointLocal, field: Int? = nil) -> @Sendable (inout IRBody) throws -> Void {
    { body in
        let place = try local.place(in: body, field: field)
        let access = AccessID(index: body.begunAccesses.count)
        body.blocks[0].statements.append(.begin(access, Access(.modify, to: place, at: nowhere)))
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
        change: store(to: .named("borrowed")),
        message: "the IR stores to %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a borrowed parameter",
        change: store(to: .named("borrowed"), field: 1),
        message: "the IR stores to part of %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a borrowed parameter",
        change: modify(.named("borrowed")),
        message: "the IR begins a modify access to %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a borrowed parameter",
        change: modify(.named("borrowed"), field: 0),
        message: "the IR begins a modify access to part of %0, \(borrowedParameter)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a 'let'",
        change: store(to: .named("fixed"), field: 0),
        message: "the IR stores to part of %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a 'let'",
        change: modify(.named("fixed")),
        message: "the IR begins a modify access to %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a 'let'",
        change: modify(.named("fixed"), field: 1),
        message: "the IR begins a modify access to part of %3, \(fixedLet)",
    ),
    ReadOnlyChange(
        testDescription: "a store to part of a 'ref let'",
        change: store(to: .named("view"), field: 0),
        message: "the IR stores to part of %4, \(viewReferenceLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to a 'ref let'",
        change: modify(.named("view")),
        message: "the IR begins a modify access to %4, \(viewReferenceLet)",
    ),
    ReadOnlyChange(
        testDescription: "a modify access to part of a 'ref let'",
        change: modify(.named("view"), field: 1),
        message: "the IR begins a modify access to part of %4, \(viewReferenceLet)",
    ),
    // Every block is checked, whether or not a path reaches it.
    ReadOnlyChange(
        testDescription: "a store to a borrowed parameter in a block no path reaches",
        change: inABlockNoPathReaches(store(to: .named("borrowed"))),
        message: "the IR stores to %0, \(borrowedParameter)",
    ),
]

private let allowedChanges = [
    AllowedChange(testDescription: "a store that gives a 'let' its value", change: store(to: .named("fixed"))),
    AllowedChange(testDescription: "a store that gives a 'ref let' its value", change: store(to: .named("view"))),
    AllowedChange(testDescription: "a store to a 'var'", change: store(to: .named("free"))),
    AllowedChange(testDescription: "a store to part of a 'var'", change: store(to: .named("free"), field: 0)),
    AllowedChange(testDescription: "a modify access to a 'var'", change: modify(.named("free"))),
    AllowedChange(testDescription: "a modify access to part of a 'var'", change: modify(.named("free"), field: 1)),
    AllowedChange(testDescription: "a store to an owned parameter", change: store(to: .named("owned"))),
    AllowedChange(
        testDescription: "a store to part of an owned parameter", change: store(to: .named("owned"), field: 0),
    ),
    AllowedChange(testDescription: "a modify access to an owned parameter", change: modify(.named("owned"))),
    AllowedChange(
        testDescription: "a modify access to part of an owned parameter", change: modify(.named("owned"), field: 1),
    ),
    AllowedChange(testDescription: "a store to a mutable parameter", change: store(to: .named("changed"))),
    AllowedChange(
        testDescription: "a store to part of a mutable parameter", change: store(to: .named("changed"), field: 0),
    ),
    AllowedChange(testDescription: "a modify access to a mutable parameter", change: modify(.named("changed"))),
    AllowedChange(
        testDescription: "a modify access to part of a mutable parameter",
        change: modify(.named("changed"), field: 1),
    ),
    AllowedChange(testDescription: "a store to a temporary", change: store(to: .temporary)),
    AllowedChange(testDescription: "a store to part of a temporary", change: store(to: .temporary, field: 0)),
    AllowedChange(testDescription: "a modify access to a temporary", change: modify(.temporary)),
]
