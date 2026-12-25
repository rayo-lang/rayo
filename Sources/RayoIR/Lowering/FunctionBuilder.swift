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

    /// Whether lowering made `local`, which no source names, to hold a value.
    func isTemporary(_ local: borrowing LocalID) -> Bool {
        locals[local.index].name == nil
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

    /// Adds a temporary of `type` to the function, starts its life in the current block, and returns it.
    mutating func newTemporary(_ type: consuming RayoType) -> LocalID {
        let temporary = LocalID(index: locals.count)
        locals.append(.temporary(type))
        emit(.declare(temporary))
        return temporary
    }
}
