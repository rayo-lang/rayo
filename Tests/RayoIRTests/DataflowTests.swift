import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import Testing

struct DataflowTests {
    @Test func `going forward, a block's entry holds what every path into it brings`() throws {
        let results = try solve(EvaluatedOperands(direction: .forward), diamond)
        let join = try #require(states(of: results, in: 3))
        #expect(join[0] == [2, 4, 6])
        #expect(join[1] == [2, 4, 6, 8])
        #expect(join[2] == [2, 4, 6, 8, 9])
    }

    @Test func `going backward, a block's exit holds what every path out of it brings`() throws {
        let results = try solve(EvaluatedOperands(direction: .backward), diamond)
        let branch = try #require(states(of: results, in: 0))
        #expect(branch[2] == [4, 6, 8, 9])
        #expect(branch[0] == [2, 4, 6, 8, 9])
        #expect(states(of: results, in: 3)?[0] == [8, 9])
    }

    @Test func `solves in either direction can share one build of a body's effects`() throws {
        let body = try body(of: diamond)
        let effects = BodyEffects(body)
        let forward = DataflowSolver.solve(
            from: EvaluatedOperands(direction: .forward), through: body, effects: effects, knowing: (),
        )
        let backward = DataflowSolver.solve(
            from: EvaluatedOperands(direction: .backward), through: body, effects: effects, knowing: (),
        )
        #expect(states(of: forward, in: 3)?[2] == [2, 4, 6, 8, 9])
        #expect(states(of: backward, in: 0)?[0] == [2, 4, 6, 8, 9])
    }

    // The loop's header is bb1, whose first point is its entry, and whose second follows its test's declaration.
    @Test(arguments: [
        (DataflowDirection.forward, 0, Set([2, 3, 4])),
        (DataflowDirection.backward, 1, Set([3, 4, 6])),
    ])
    func `a loop's header holds what each pass of its body brings, in either direction`(
        direction: DataflowDirection, point: Int, expected: Set<Int>,
    ) throws {
        let source = """
            func f(_ x: Int) {
                _ = x
                while x < 3 {
                    _ = x
                }
                _ = x
            }
            """
        let results = try solve(EvaluatedOperands(direction: direction), source)
        #expect(states(of: results, in: 1)?[point] == expected)
    }

    @Test func `going forward, nested loops hand on what every pass of each body brings`() throws {
        let results = try solve(EvaluatedOperands(direction: .forward), nestedLoops)
        // The inner loop's header is bb4, and the outer loop's exit bb3.
        #expect(states(of: results, in: 4)?.first == [2, 3, 4, 5, 7])
        #expect(states(of: results, in: 3)?.first == [2, 3, 4, 5, 7])
    }

    @Test(arguments: [DataflowDirection.forward, .backward])
    func `the last crossing of each block starts from the state it settles on, in either direction`(
        direction: DataflowDirection,
    ) throws {
        let body = try body(of: nestedLoops)
        let start = EvaluatedOperands(direction: direction)
        let settled = DataflowSolver.solve(from: start, through: body, knowing: ())

        var lastStarts = [Set<Int>?](repeating: nil, count: body.blocks.count)
        var crossings = 0
        DataflowSolver.solve(from: start, through: body, knowing: ()) { block, state, effects in
            lastStarts[block.index] = state.lines
            crossings += 1
            state.apply(effects.all, in: ())
        }

        #expect(lastStarts == body.blocks.indices.map { settled.boundaryState(of: BlockID(index: $0))?.lines })
        // A pass of each loop's body adds to its header's state, so the solver crosses some block more than once.
        #expect(crossings > body.blocks.count)
    }

    @Test func `going backward, a loop that no path leaves starts from the start state`() throws {
        // The loop's header is bb1 and its body bb2, which goes back to it; its exit, bb3, no path reaches.
        let source = """
            func f(_ x: Int) {
                _ = x
                while true {
                    _ = x
                }
            }
            """
        let results = try solve(EvaluatedOperands(direction: .backward), source)
        #expect(states(of: results, in: 1)?[0] == [4])
        #expect(states(of: results, in: 0)?[0] == [2, 4])
    }

    // Each of the loop's exit, after the `return`, and the jump back to its header, after the body, is a block that
    // no path from the entry reaches.
    @Test(arguments: [DataflowDirection.forward, .backward])
    func `a block that no path from the entry reaches has no state, in either direction`(
        direction: DataflowDirection,
    ) throws {
        let source = """
            func f(_ x: Int) -> Int {
                while true {
                    return x
                }
            }
            """
        let body = try body(of: source)
        let unreached = body.blocks.indices.filter { $0 > 2 }
        #expect(unreached.count == 2)
        let results = try solve(EvaluatedOperands(direction: direction), source)
        #expect(unreached.allSatisfy { states(of: results, in: $0) == nil })
    }

    @Test(arguments: [
        (DataflowDirection.forward, [0, 1, 2, 3], [Set(), Set([2]), Set([2, 3]), Set([2, 3, 4])]),
        (DataflowDirection.backward, [3, 2, 1, 0], [Set(), Set([4]), Set([3, 4]), Set([2, 3, 4])]),
    ])
    func `a walk lends the state at each point of a block once, in the analysis's direction`(
        direction: DataflowDirection, points: [Int], expected: [Set<Int>],
    ) throws {
        let results = try solve(EvaluatedOperands(direction: direction), twoReadsAndAReturn)
        var visited: [(point: Int, lines: Set<Int>)] = []
        results.walk(BlockID(index: 0)) { visited.append(($0, $1.lines)) }
        #expect(visited.map(\.point) == points)
        #expect(visited.map(\.lines) == expected)
    }

    @Test(arguments: [
        (DataflowDirection.forward, [2, 3, 4], [Set(), Set([2]), Set([2, 3])]),
        (DataflowDirection.backward, [4, 3, 2], [Set(), Set([4]), Set([3, 4])]),
    ])
    func `a walk of effects lends each effect once, with the state just before it in the analysis's direction`(
        direction: DataflowDirection, lines: [Int], expected: [Set<Int>],
    ) throws {
        let results = try solve(EvaluatedOperands(direction: direction), twoReadsAndAReturn)
        var visited: [(line: Int, lines: Set<Int>)] = []
        results.walkEffects(of: BlockID(index: 0)) { effect, state in
            guard case .read(_, let range) = effect else { return }
            visited.append((range.start.line, state.lines))
        }
        #expect(visited.map(\.line) == lines)
        #expect(visited.map(\.lines) == expected)
    }

    // Each statement reads, and the return reads and then leaves the function, so the block has four effects.
    @Test(arguments: [
        (DataflowDirection.forward, [0, 1, 2, 3, 4], [[], [2], [2, 3], [2, 3, 4], [2, 3, 4]]),
        (DataflowDirection.backward, [4, 3, 2, 1, 0], [[], [], [4], [3, 4], [2, 3, 4]]),
    ] as [(DataflowDirection, [Int], [Set<Int>])])
    func `a walk between effects lends the state before a block's first effect, and after each of its effects`(
        direction: DataflowDirection, counts: [Int], expected: [Set<Int>],
    ) throws {
        let results = try solve(EvaluatedOperands(direction: direction), twoReadsAndAReturn)
        var visited: [(effectsBefore: Int, lines: Set<Int>)] = []
        results.walkBetweenEffects(of: BlockID(index: 0)) { visited.append(($0, $1.lines)) }
        #expect(visited.map(\.effectsBefore) == counts)
        #expect(visited.map(\.lines) == expected)
    }

    // Going forward, the block after the last loop holds every loop's reads; going backward, the entry block does.
    @Test(arguments: [DataflowDirection.forward, .backward])
    func `loops in a row hand on what every pass of each brings, in either direction`(
        direction: DataflowDirection,
    ) throws {
        let source = loopsInARow(3)
        let body = try body(of: source)
        let block = switch direction {
        case .forward: try #require(body.blocks.firstIndex { $0.terminator == .return(nil) })
        case .backward: 0
        }
        let results = try solve(EvaluatedOperands(direction: direction), source)
        #expect(states(of: results, in: block)?.first == [2, 3, 5, 6, 8, 9])
    }

    // The solver checks its merges only in a debug build, which is how the tests run.
    @Test func `in a debug build, a merge that shrinks a block's state stops the solver`() async {
        await #expect(processExitsWith: .failure) {
            let source = """
                func f(_ x: Int) {
                    _ = x
                    while x < 3 {
                        _ = x
                    }
                }
                """
            _ = try solve(EvaluatedOperands(direction: .forward, merge: .keepingLatest), source)
        }
    }
}

/// A function that branches from its first block to the second or the third, both of which go on to the fourth,
/// which returns `x`. Each block reads `x` on a line of its own, and the return on line 9.
private let diamond = """
    func f(_ x: Int) -> Int {
        _ = x
        if true {
            _ = x
        } else {
            _ = x
        }
        _ = x
        return x
    }
    """

/// A function of two nested loops. The outer loop's header is bb1, its exit bb3, the inner loop's header bb4, and the
/// inner loop's exit, bb6, goes back to the outer loop's header.
private let nestedLoops = """
    func f(_ x: Int) {
        while x < 3 {
            _ = x
            while x < 4 {
                _ = x
            }
            _ = x
        }
        _ = x
    }
    """

/// A function of one block, which reads `x` on lines 2 and 3, and returns it on line 4.
private let twoReadsAndAReturn = """
    func f(_ x: Int) -> Int {
        _ = x
        _ = x
        return x
    }
    """

/// A function that runs `count` loops one after another, each of whose header and body reads `x` on a line of its own,
/// so each pass of a body adds to its header's state.
private func loopsInARow(_ count: Int) -> String {
    let loops = (0..<count).map { _ in "    while x < 3 {\n        _ = x\n    }" }
    return "func f(_ x: Int) {\n" + loops.joined(separator: "\n") + "\n}"
}

/// The source lines of the operands that a function may evaluate before a point going forward, or after it going
/// backward.
private struct EvaluatedOperands: DataflowState {
    /// How a state merges with another where two paths meet.
    enum Merge {
        /// Keeps the lines of both, which only grows the state.
        case union
        /// Keeps only the later state's, which can shrink it.
        case keepingLatest
    }

    let direction: DataflowDirection
    var merge = Merge.union
    var lines: Set<Int> = []

    func merged(with other: EvaluatedOperands) -> EvaluatedOperands {
        switch merge {
        case .union: EvaluatedOperands(direction: direction, merge: merge, lines: lines.union(other.lines))
        case .keepingLatest: other
        }
    }

    mutating func apply(_ effect: Effect, in function: Void) {
        // Only a read or a move evaluates an operand.
        switch effect {
        case .read(_, let range), .move(_, let range): lines.insert(range.start.line)
        case .store, .begin, .use, .end, .depend, .declare, .retire, .exit, .otherTargetRead: break
        }
    }
}

/// Solves the walk from `start` through the function `f` that `source` declares.
private func solve(_ start: EvaluatedOperands, _ source: String) throws -> DataflowResults<EvaluatedOperands> {
    DataflowSolver.solve(from: start, through: try body(of: source), knowing: ())
}

/// The body of the function `f`, which takes an Int `x`, that `source` declares. A `main` that calls it follows.
private func body(of source: String) throws -> IRBody {
    let program = try lowered(source + "\nfunc main() {\n    _ = f(1)\n}")
    #expect(IRVerifier.verify(program, from: .lowering) == nil)
    let id = try #require(program.functions.ids.first { program.functions[$0].name.hasPrefix("f(") })
    return try #require(program.bodies[id])
}

/// The lines at each point of the block at `index`, which `results` settle on, in the order of the points; nil where
/// no state reaches the block.
private func states(of results: DataflowResults<EvaluatedOperands>, in index: Int) -> [Set<Int>]? {
    var states: [Int: Set<Int>] = [:]
    guard results.walk(BlockID(index: index), visit: { states[$0] = $1.lines }) else { return nil }
    return states.sorted { $0.key < $1.key }.map(\.value)
}
