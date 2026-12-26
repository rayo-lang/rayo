import RayoCheckedModule
import RayoSource

/// Builds one IR body's blocks and locals.
struct FunctionBuilder: ~Copyable {
    /// A block as lowering builds it, which has no terminator until lowering leaves it.
    private struct PendingBlock {
        var statements: [Statement] = []
        var terminator: Terminator?
    }

    private var locals: [IRLocal]
    private var blocks = [PendingBlock()]
    private var current = BlockID(index: 0)
    /// How many accesses the body begins so far, which numbers the next.
    private var accessCount = 0
    /// The block that starts the life of each reference declared so far.
    private var referenceBlocks: [LocalID: BlockID] = [:]

    init(locals: consuming [IRLocal]) {
        self.locals = locals
    }

    /// Makes the IR body of the blocks and locals built so far, every block of which has ended.
    consuming func body() -> IRBody {
        // Each pending block becomes the block it was built as, with its terminator.
        let blocks = blocks.map { block in
            guard let terminator = block.terminator else {
                preconditionFailure("a block was left unterminated")
            }
            return BasicBlock(statements: block.statements, terminator: terminator)
        }
        return IRBody(locals: locals, blocks: blocks)
    }

    /// Whether `local` names a place, whose address it holds.
    func isReference(_ local: borrowing LocalID) -> Bool {
        locals[local.index].isReference
    }

    /// Whether `local` is a reference that lowering added, to lead to a place that a branch lends.
    func isTemporaryReference(_ local: borrowing LocalID) -> Bool {
        if case .temporaryReference = locals[local.index] {
            true
        } else {
            false
        }
    }

    /// Whether `local`, which the source doesn't name, holds a value.
    func isTemporary(_ local: borrowing LocalID) -> Bool {
        if case .temporary = locals[local.index] {
            true
        } else {
            false
        }
    }

    mutating func newBlock() -> BlockID {
        blocks.append(PendingBlock())
        return BlockID(index: blocks.count - 1)
    }

    /// Ends the current block with `terminator`.
    mutating func end(with terminator: consuming Terminator) {
        blocks[current.index].terminator = terminator
    }

    /// Ends the current block with `terminator`, and continues in `next`.
    mutating func end(with terminator: consuming Terminator, continuingIn next: consuming BlockID) {
        end(with: terminator)
        resume(in: next)
    }

    /// Goes on in `block`, which hasn't ended.
    mutating func resume(in block: consuming BlockID) {
        precondition(blocks[block.index].terminator == nil, "a block that has ended takes no more statements")
        current = block
    }

    mutating func emit(
        _ value: consuming Rvalue,
        into destination: consuming Destination?,
        range: consuming SourceLocation
    ) {
        emit(.compute(destination: destination, value: value, range: range))
    }

    mutating func emit(_ statement: consuming Statement) {
        blocks[current.index].statements.append(statement)
    }

    /// Begins `access` in the current block, and returns its ID. Lowering writes no end: the ownership stage works
    /// out where each access ends.
    mutating func begin(_ access: consuming Access) -> AccessID {
        let id = AccessID(index: accessCount)
        accessCount += 1
        emit(.begin(id, access))
        return id
    }

    /// Starts the life of `local` in the current block.
    mutating func declare(_ local: borrowing LocalID) {
        if isReference(local) {
            referenceBlocks[copy local] = current
        }
        emit(.declare(copy local))
    }

    /// Adds a temporary of `type` to the function, starts its life, and returns it. Its life starts in the current
    /// block, or, where `reference` will name the temporary or a part of it, in the block where the reference's life
    /// started, so that every path to a use of the reference has started both.
    mutating func newTemporary(_ type: consuming RayoType, namedBy reference: consuming LocalID? = nil) -> LocalID {
        add(.temporary(type), namedBy: reference)
    }

    /// Adds a temporary that refers to a place of `type`, which lowering lends, and starts its life as
    /// `newTemporary(_:namedBy:)` does.
    mutating func newReference(to type: consuming RayoType, namedBy reference: consuming LocalID?) -> LocalID {
        add(.temporaryReference(to: type), namedBy: reference)
    }

    /// Adds `local` to the function, and starts its life in the current block or in that of `reference`.
    private mutating func add(_ local: consuming IRLocal, namedBy reference: consuming LocalID?) -> LocalID {
        // Number it.
        let id = LocalID(index: locals.count)
        locals.append(local)

        // Start its life here where no reference outside this block needs it.
        guard let reference else {
            declare(copy id)
            return id
        }

        // Otherwise start it where the reference's started, whose block may have ended.
        guard let block = referenceBlocks[reference] else {
            preconditionFailure("a reference's life starts before it is given a place")
        }
        blocks[block.index].statements.append(.declare(copy id))
        if isReference(id) {
            referenceBlocks[copy id] = block
        }
        return id
    }
}
