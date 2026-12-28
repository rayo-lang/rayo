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
    /// The block that lowering adds statements to.
    private(set) var current = BlockID(index: 0)
    /// How many accesses the body begins so far, which numbers the next.
    private var accessCount = 0
    /// The block that starts the life of each reference declared so far.
    private var referenceBlocks: [LocalID: BlockID] = [:]
    /// How many declarations lowering had made when it declared each local.
    private var declarationNumbers: [LocalID: Int] = [:]
    private var declarationCount = 0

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

    /// The declaration of `local`.
    func local(_ local: borrowing LocalID) -> IRLocal {
        locals[local.index]
    }

    /// How many locals the body has so far.
    var localCount: Int {
        locals.count
    }

    /// Whether `local` names a place, whose address it holds.
    func isReference(_ local: borrowing LocalID) -> Bool {
        locals[local.index].isReference
    }

    /// Whether `local` is a reference that lowering added, to lead to the place that a branch gives.
    func isTemporaryReference(_ local: borrowing LocalID) -> Bool {
        if case .temporaryReference = locals[local.index] {
            true
        } else {
            false
        }
    }

    /// Whether `local` is a reference that lowering added, to lead to a value that each branch gives up.
    func isTakenReference(_ local: borrowing LocalID) -> Bool {
        if case .temporaryReference(_, isTaken: true) = locals[local.index] {
            true
        } else {
            false
        }
    }

    /// Whether `local` was declared after `reference`, as one that belongs to a branch which gives `reference` its
    /// place is. A parameter, which nothing declares, comes before every reference.
    func isDeclared(_ local: borrowing LocalID, after reference: borrowing LocalID) -> Bool {
        guard let number = declarationNumbers[local], let referenceNumber = declarationNumbers[reference] else {
            return false
        }
        return number > referenceNumber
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
        declarationNumbers[copy local] = declarationCount
        declarationCount += 1
        emit(.declare(copy local))
    }

    /// Adds a temporary of `type` to the function, starts its life, and returns it. Its life starts in the current
    /// block, or, where `reference` will name the temporary or a part of it, in the block where the reference's life
    /// started, so that every path to a use of the reference has started both.
    mutating func newTemporary(_ type: consuming RayoType, namedBy reference: consuming LocalID? = nil) -> LocalID {
        add(.temporary(type), namedBy: reference)
    }

    /// Adds a temporary of `type` to the function, and starts its life in `block`, which every path to its use has run
    /// and which may have ended.
    mutating func newTemporary(_ type: consuming RayoType, startingIn block: borrowing BlockID) -> LocalID {
        let id = LocalID(index: locals.count)
        locals.append(.temporary(type))
        blocks[block.index].statements.append(.declare(copy id))
        return id
    }

    /// Adds a temporary that refers to a place of `type`, which a branch lends, and starts its life as
    /// `newTemporary(_:namedBy:)` does.
    mutating func newReference(to type: consuming RayoType, namedBy reference: consuming LocalID?) -> LocalID {
        add(.temporaryReference(to: type, isTaken: false), namedBy: reference)
    }

    /// Adds a temporary that refers to a place of `type`, whose value a branch gives up, and starts its life in the
    /// current block.
    mutating func newTakenReference(to type: consuming RayoType) -> LocalID {
        add(.temporaryReference(to: type, isTaken: true), namedBy: nil)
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
