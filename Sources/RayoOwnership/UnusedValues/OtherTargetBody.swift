import RayoCheckedModule
import RayoIR
import RayoSource

/// Builds a body as a run on another target goes through it: at each `static if` where that run parts from this
/// target's, it takes its own steps to where it goes on. The body says which values that run reads, and never runs.
struct OtherTargetBody: ~Copyable {
    /// The steps that one target's run takes at each `static if` of a body, in the order of its forks, or nil where it
    /// does as this target's run.
    typealias Run = [[RunStep<LocalPlace>]?]

    /// The blocks that a loop's jumps go to.
    private struct Loop {
        let next: BlockID
        let exit: BlockID
    }

    /// What a temporary holds.
    private enum Temporary: Hashable {
        /// A value of the type that no code here computes.
        case unknown(RayoType)
        /// An old value of the type, taken out of its place to be destroyed.
        case displaced(RayoType)

        var type: RayoType {
            switch self {
            case .unknown(let type),
                .displaced(let type):
                type
            }
        }
    }

    /// The body so far. Those of its blocks that this target alone runs stay in it, where no path reaches them.
    private var body: IRBody
    private let types: TypeTable
    /// The block that takes the next step, and the statements that it has so far.
    private var current = BlockID(index: 0)
    private var statements: [Statement] = []
    /// The temporaries added so far, by what they hold. The states of an analysis grow with the body's locals, so the
    /// steps share these.
    private var temporaries: [Temporary: LocalID] = [:]

    /// The loops of the run's own steps that hold the next one, the innermost last.
    private var loops: [Loop] = []
    /// What each jump out of the current `static if` does.
    private var exits: [RunJump: OtherTargetFork.Exit] = [:]
    /// The block that does it, for each of those taken so far.
    private var exitBlocks: [RunJump: BlockID] = [:]

    /// `body` as the run on each other target goes through it, once for those whose runs are the same, and leaving out
    /// a run that never parts from this target's. `types` holds the program's structs.
    static func bodies(elsewhereOf body: borrowing IRBody, types: borrowing TypeTable) -> [IRBody] {
        // Gather what each target's run does at every fork.
        let forks = body.blocks.flatMap { block in block.statements.compactMap(\.fork) }
        var runs: [Run] = []
        for target in forks.first?.runs.steps.indices ?? 0..<0 {
            let run = forks.map { $0.runs.steps[target] }
            if run.contains(where: { $0 != nil }), !runs.contains(run) {
                runs.append(run)
            }
        }

        // Send each run its own way.
        return runs.map { run in
            var builder = OtherTargetBody(body: copy body, types: copy types)
            builder.follow(run)
            return builder.body
        }
    }

    private init(body: consuming IRBody, types: consuming TypeTable) {
        self.body = body
        self.types = types
    }

    /// Has each block that comes to a fork go on as `run` does there.
    private mutating func follow(_ run: consuming Run) {
        var steps = run[...]
        for index in body.blocks.indices {
            follow(from: BlockID(index: index), taking: &steps)
        }
    }

    /// Has `block` go on as a run does at each fork in it, where `steps` holds what it does there and at each fork
    /// after those.
    private mutating func follow(from block: consuming BlockID, taking steps: inout ArraySlice<Run.Element>) {
        let whole = body.blocks[block.index]
        let forks = whole.statements.count { $0.fork != nil }
        let taken = steps.prefix(forks)
        steps = steps.dropFirst(forks)
        guard forks > 0 else {
            return
        }

        // Keep the statements up to where the run first parts from this target's.
        (current, statements) = (block, [])
        var ahead = taken
        for statement in whole.statements {
            guard let fork = statement.fork else {
                statements.append(statement)
                continue
            }
            if let steps = ahead.removeFirst() {
                (exits, exitBlocks) = (fork.exits, [:])
                add(steps)
                end(with: .goto(fork.end))
                return
            }
        }
        end(with: whole.terminator)
    }
}

// MARK: - Steps

private extension OtherTargetBody {
    /// Adds `steps`, which a run takes from the current block on.
    mutating func add(_ steps: borrowing [RunStep<LocalPlace>]) {
        for step in copy steps {
            switch step {
            case .read(let part, let range):
                let value = Operand.read(place(of: part), at: range)
                statements.append(.compute(destination: nil, value: .operand(value), range: range))
            case .assign(let part, let range):
                assign(to: place(of: part), at: range)
            case .choice(let ways):
                add(choiceOf: ways)
            case .loop(let test, let alwaysHolds, let body):
                addLoop(testing: test, alwaysHolds: alwaysHolds, running: body)
            case .jump(let jump):
                add(jump)
            }
        }
    }

    /// Adds a new value for `place`, which the source assigns at `range`. A temporary stands for the value, which no
    /// code here computes.
    mutating func assign(to place: borrowing Place, at range: borrowing SourceLocation) {
        // Take out an old value that has something to destroy, as an assignment does.
        let type = place.type(in: body, types: types)
        let old = types.needsDestroying(type) ? temporary(for: .displaced(type)) : nil
        if let old {
            statements.append(.displace(copy place, into: old, at: copy range))
        }

        // Store the new value, and then destroy the old one.
        let value = Operand.move(Place(root: .local(temporary(for: .unknown(type)))), at: copy range)
        let destination = Destination(copy place, at: copy range)
        statements.append(.compute(destination: destination, value: .operand(value), range: copy range))
        if let old {
            statements.append(.destroy(Destruction(of: Place(root: .local(old)), at: copy range)))
        }
    }

    /// Adds a choice between `ways`, each some steps.
    mutating func add(choiceOf ways: borrowing [[RunStep<LocalPlace>]]) {
        // Every way but the last turns off where the run comes to it. No run goes on where there is none.
        guard let last = ways.last else {
            leave(with: .unreachable)
            return
        }
        let after = newBlock()
        for way in (copy ways).dropLast() {
            let (start, next) = (newBlock(), newBlock())
            end(with: choice(between: start, and: next), continuingIn: start)
            add(way)
            end(with: .goto(after), continuingIn: next)
        }

        // The last is the one left, and they meet after it.
        add(last)
        end(with: .goto(after), continuingIn: after)
    }

    /// Adds a loop that takes `test` before each pass, which takes `body`.
    mutating func addLoop(
        testing test: borrowing [RunStep<LocalPlace>],
        alwaysHolds: consuming Bool,
        running body: borrowing [RunStep<LocalPlace>],
    ) {
        // Test the condition, whose jumps are of the loop around.
        let (header, pass, exit) = (newBlock(), newBlock(), newBlock())
        end(with: .goto(header), continuingIn: header)
        add(test)
        end(with: alwaysHolds ? .goto(pass) : choice(between: pass, and: exit), continuingIn: pass)

        // Take a pass, and test it again.
        loops.append(Loop(next: header, exit: exit))
        add(body)
        loops.removeLast()
        end(with: .goto(header), continuingIn: exit)
    }

    /// Adds `jump`, which goes on in the innermost loop of the run's own steps, or out of the `static if`.
    mutating func add(_ jump: borrowing RunJump) {
        let target: BlockID? = switch copy jump {
        case .break where !loops.isEmpty:
            loops[loops.count - 1].exit
        case .continue where !loops.isEmpty:
            loops[loops.count - 1].next
        case .return,
            .break,
            .continue:
            exitBlock(of: jump)
        }
        leave(with: target.map { .goto($0) } ?? .unreachable)
    }

    /// The block that ends the scopes which `jump` leaves as it leaves the `static if`, one for all the jumps of a
    /// kind there, or nil where the jump goes nowhere.
    mutating func exitBlock(of jump: borrowing RunJump) -> BlockID? {
        // Make the block for the first such jump.
        if exitBlocks[copy jump] == nil, let exit = exits[copy jump] {
            let block = newBlock()
            body.blocks[block.index] = BasicBlock(statements: exit.ending, terminator: exit.terminator)
            exitBlocks[copy jump] = block
        }
        return exitBlocks[copy jump]
    }
}

// MARK: - Blocks and places

private extension OtherTargetBody {
    /// The place of `part`, where the name of its local leads.
    mutating func place(of part: borrowing LocalPlace) -> Place {
        let root: PlaceRoot = body.locals[part.local.index].isReference
            ? .referent(of: part.local) : .local(part.local)
        let steps = part.steps.map { step -> PlaceStep in
            switch step {
            case .field(let index):
                .field(index)
            case .element(let index?):
                .element(index)
            // An index that a local holds may be any.
            case .element(nil):
                .elementAt(temporary(for: .unknown(.uint)))
            }
        }
        return Place(root: root, steps: steps)
    }

    /// The temporary that holds `held`, which is added to the body the first time.
    private mutating func temporary(for held: borrowing Temporary) -> LocalID {
        if let added = temporaries[copy held] {
            return added
        }
        let added = LocalID(index: body.locals.count)
        body.locals.append(.temporary(held.type))
        temporaries[copy held] = added
        return added
    }

    mutating func newBlock() -> BlockID {
        body.blocks.append(BasicBlock(statements: [], terminator: .unreachable))
        return BlockID(index: body.blocks.count - 1)
    }

    /// Goes on in either block. No analysis asks what picks one.
    func choice(between first: consuming BlockID, and second: consuming BlockID) -> Terminator {
        .branch(.constant(.bool(true)), then: first, otherwise: second)
    }

    /// Ends the current block with `terminator`.
    mutating func end(with terminator: consuming Terminator) {
        body.blocks[current.index] = BasicBlock(statements: statements, terminator: terminator)
    }

    /// Ends the current block with `terminator`, and goes on in `next`.
    mutating func end(with terminator: consuming Terminator, continuingIn next: consuming BlockID) {
        end(with: terminator)
        (current, statements) = (next, [])
    }

    /// Ends the current block with `terminator`, and goes on in one that no path reaches.
    mutating func leave(with terminator: consuming Terminator) {
        end(with: terminator, continuingIn: newBlock())
    }
}

private extension Statement {
    var fork: OtherTargetFork? {
        guard case .forkOnOtherTargets(let fork) = self else {
            return nil
        }
        return fork
    }
}
