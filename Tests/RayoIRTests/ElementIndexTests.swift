import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR that steps into an element at an index a local holds, where nothing checks that index against the array's
/// count, and what the verifier says is wrong with it. Lowering checks each such index just before the step, so the
/// test changes the check, or what stores the index, in the IR its source lowers to.
struct UncheckedIndex: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// Changes `main`'s body, given the position in its first block of the check of the index that `main` reads its
    /// array at.
    let change: @Sendable (inout IRBody, _ check: Int) throws -> Void
    let message: String
}

/// A statement or terminator that names an element of an array of two Bools at an index, whose check the test
/// removes.
struct NamedElement: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `main` runs after it declares the array `a` and the UInt `i`, which names `a[i]`.
    let naming: String
    /// Changes `main`'s body further, so that it names the element in the way the test means.
    var change: @Sendable (inout IRBody) throws -> Void = { _ in }
}

@Suite("Verifying that each index a local holds is checked against its array's count")
struct ElementIndexTests {
    @Test(arguments: uncheckedIndices)
    func `is a violation that names the local and the count`(index: UncheckedIndex) throws {
        var program = try lowered(indexing)
        try program.changeBody(of: "main.main()") { body in try index.change(&body, try checkOfTheIndex(in: body)) }
        let violation = IRViolation(function: "main.main()", message: index.message)
        #expect(IRVerifier.verify(program, from: .lowering) == violation)
    }

    @Test(arguments: namedElements)
    func `an unchecked index is a violation however a statement or terminator names its element`(
        element: NamedElement,
    ) throws {
        var program = try lowered("""
            func show(_ b: &Bool) {}
            func nothing() {}
            func main() {
                var a: [2 of Bool] = .init(repeating: true)
                let i: UInt = 1
                \(element.naming)
            }
            """)
        try program.changeBody(of: "main.main()") { body in
            body.blocks[0].statements.remove(at: try checkOfTheIndex(in: body))
            try element.change(&body)
        }
        let message = "the IR indexes an array of 2 elements at %2, which no statement stores"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }

    @Test func `a temporary index stored only by a check below its array's count is no violation`() throws {
        #expect(IRVerifier.verify(try lowered(indexing), from: .lowering) == nil)
    }

    @Test func `an index into an inner array is checked against the inner array's count`() throws {
        var program = try lowered("""
            func main() {
                let a: [2 of [3 of Int]] = .init(repeating: .init(repeating: 0))
                let i: UInt = 1
                _ = a[0][i]
            }
            """)
        // Lowering checks the index against 3, the inner array's count; the test checks it against the outer's.
        try program.changeBody(of: "main.main()") { try recheck(try checkOfTheIndex(in: $0), in: &$0, below: 2) }
        let message = "the IR indexes an array of 3 elements at %3, which it changes without checking it is below 3"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }
}

/// A program whose `main` holds an array of two Ints in `a` (`%0`), the UInt `i` (`%1`) and the UInt `j` (`%2`), and
/// reads the element of `a` at `i`, which lowering checks into the temporary `%3`. It first lends `j` to `change`,
/// which takes a mutable UInt.
private let indexing = """
    func change(_ n: mutable &UInt) {}
    func main() {
        let a: [2 of Int] = .init(repeating: 0)
        let i: UInt = 1
        var j: UInt = 0
        change(mutable j)
        _ = a[i]
    }
    """

/// Makes the statement at `check` in the first block of `body` store the index it checks below `count` without the
/// check where `count` is nil, or check it below `count` instead.
private func recheck(_ check: Int, in body: inout IRBody, below count: Int?) throws {
    guard case .compute(let index, .index(let operand, _), let range) = body.blocks[0].statements[check] else {
        throw MissingPart.computation
    }
    let value = count.map { Rvalue.index(operand, below: $0) } ?? .operand(operand)
    body.blocks[0].statements[check] = .compute(destination: index, value: value, range: range)
}

/// The position, in the first block of `body`, of the statement that begins the first access.
private func firstBeginning(in body: IRBody) throws -> Int {
    try #require(body.blocks[0].statements.firstIndex { statement in
        guard case .begin = statement else { return false }
        return true
    })
}

/// The position, in the first block of `body`, of the statement that checks an index against its array's count.
private func checkOfTheIndex(in body: IRBody) throws -> Int {
    try #require(body.blocks[0].statements.firstIndex { statement in
        guard case .compute(_, .index, _) = statement else { return false }
        return true
    })
}

private let uncheckedIndices = [
    UncheckedIndex(
        testDescription: "an index that no statement stores",
        change: { body, check in body.blocks[0].statements.remove(at: check) },
        message: "the IR indexes an array of 2 elements at %3, which no statement stores",
    ),
    UncheckedIndex(
        testDescription: "an index that a local the source declares holds",
        change: { body, check in
            // The check stores the index in `i`, and the read after it steps by `i`.
            let i = LocalID(index: 1)
            try body.blocks[0].statements[check].replaceDestination(with: Place(root: .local(i)))
            let element = Place(root: .local(LocalID(index: 0)), steps: [.elementAt(i)])
            try body.blocks[0].statements[check + 1].replaceOperand(0, with: .read(element, at: nowhere))
        },
        message: "the IR indexes an array of 2 elements at %1, which isn't a temporary",
    ),
    UncheckedIndex(
        testDescription: "an index stored without a check",
        change: { body, check in try recheck(check, in: &body, below: nil) },
        message: "the IR indexes an array of 2 elements at %3, which it changes without checking it is below 2",
    ),
    UncheckedIndex(
        testDescription: "an index checked against another count than its array's",
        change: { body, check in try recheck(check, in: &body, below: 3) },
        message: "the IR indexes an array of 2 elements at %3, which it changes without checking it is below 2",
    ),
    UncheckedIndex(
        testDescription: "an index that a call may change through a modify access",
        change: { body, check in
            // After the check, `main` lends the checked index to `change`, as it lent `j`.
            let begin = try firstBeginning(in: body)
            guard case .begin(_, var access) = body.blocks[0].statements[begin] else { throw MissingPart.call }
            access.place = Place(root: .local(LocalID(index: 3)))
            var call = body.blocks[0].statements[begin + 1]
            try call.replaceArguments(with: [.access(AccessID(index: 1))])
            body.blocks[0].statements.insert(contentsOf: [.begin(AccessID(index: 1), access), call], at: check + 1)
        },
        message: "the IR indexes an array of 2 elements at %3, which it changes without checking it is below 2",
    ),
]

private let namedElements = [
    NamedElement(
        testDescription: "an operand that moves the element",
        naming: "_ = a[i]",
        change: { body in
            try body.changeLastStatement { statement, _ in
                guard case .compute(_, .operand(.read(let place, let range)), _) = statement else {
                    throw MissingPart.computation
                }
                try statement.replaceOperand(0, with: .move(place, at: range))
            }
        },
    ),
    NamedElement(testDescription: "a store to the element", naming: "a[i] = false\n_ = a[0]"),
    NamedElement(testDescription: "an access to the element", naming: "show(a[i])"),
    NamedElement(
        testDescription: "a dependence of the element on an access",
        naming: "show(a[i])",
        change: { body in
            // The access reaches the array's first element, and the element at `i` depends on it.
            let element = Place(root: .local(LocalID(index: 0)), steps: [.elementAt(LocalID(index: 2))])
            try body.changeAccess(AccessID(index: 0)) { $0.place = element.prefix(0).appending(.element(0)) }
            let dependence = Statement.depend(element, on: AccessID(index: 0))
            body.blocks[0].statements.insert(dependence, at: try firstBeginning(in: body) + 1)
        },
    ),
    NamedElement(testDescription: "a branch on the element", naming: "if a[i] { nothing() }"),
]
