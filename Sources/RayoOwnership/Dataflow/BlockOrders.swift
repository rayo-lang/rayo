import RayoIR

/// The orders that dataflow analyses carry their states through one body's blocks in. They depend on nothing but where
/// each block leads, so the walk of the blocks and the search for their loops are done once for all the analyses.
struct BlockOrders {
    /// The blocks that some path from the entry reaches, each after the blocks it leads to, except along an edge back
    /// to a block that leads to it, such as a loop's header.
    let postorder: [BlockID]
    /// The reached blocks that lead to each block, grouped by `BlockID`.
    private let predecessorGroups: BlockGroups
    /// The loops of the blocks, or nil where they have none.
    private let loops: InnermostLoops?

    init(_ body: borrowing IRBody) {
        // Walk the blocks once, and keep the orders that the analyses share.
        let walk = DepthFirstWalk(body)
        postorder = walk.postorder
        predecessorGroups = walk.predecessorGroups

        // Search for loops only where the walk met an edge back, since every loop has one.
        loops = walk.hasLoops ? InnermostLoops(walk) : nil
    }

    /// The reached blocks in an order that keeps each loop's blocks together. Otherwise each comes after those whose
    /// states flow into it going in `direction`.
    func blocks(going direction: borrowing DataflowDirection) -> [BlockID] {
        // Postorder puts each block after those it leads to, and its reverse after those that lead to it, leaving out
        // the edges back to a loop's header.
        let flowOrder = switch direction {
        case .forward:
            Array(postorder.reversed())
        case .backward:
            postorder
        }

        // With no loop to keep together, that is the order.
        guard let loops else {
            return flowOrder
        }
        return LoopNestOrder(flowOrder, around: loops).blocks
    }

    /// The reached blocks that lead to `block`.
    func predecessors(of block: borrowing BlockID) -> ArraySlice<BlockID> {
        predecessorGroups[block.index]
    }
}

/// The blocks of a function that some path from its entry reaches, in the orders a depth-first walk from the entry
/// reaches and leaves them. It records where the walk reached each block, so whether one block lies below another in
/// the walk is a lookup.
private struct DepthFirstWalk {
    /// The reached blocks, each after the blocks it leads to, except along an edge back to a block whose walk is
    /// still under way, such as a loop's header.
    private(set) var postorder: [BlockID] = []
    /// The reached blocks in the order the walk reaches them.
    private(set) var preorder: [BlockID] = []
    /// The reached blocks that lead to each block, grouped by `BlockID`, each group in the order the walk followed
    /// their edges.
    private(set) var predecessorGroups = BlockGroups()
    /// Whether an edge leads back to a block that the walk was still walking on from, as every loop has one that does.
    private(set) var hasLoops = false
    /// The position of each block in `preorder`, indexed by `BlockID`; `unreached` for a block no path reaches.
    private var reachedAt: [Int]
    /// The position in `preorder` of the last block the walk reached from each block, indexed by `BlockID`. The
    /// blocks it reached from a block are those after it in `preorder`, up to and including that one.
    private var lastReachedFrom: [Int]

    private static var unreached: Int { -1 }

    init(_ body: borrowing IRBody) {
        reachedAt = Array(repeating: Self.unreached, count: body.blocks.count)
        lastReachedFrom = Array(repeating: Self.unreached, count: body.blocks.count)

        // Walk depth first from the entry, holding the path walked so far and how many of each block's successors
        // it has followed. A block joins the postorder once all its successors are followed, and each edge followed
        // is kept as its source, grouped by the block it leads into.
        var path: [(block: BlockID, followed: Int)] = []
        var edges: [(group: Int, block: BlockID)] = []
        reach(BlockID(index: 0), from: &path)
        while let (block, followed) = path.last {
            let successors = body.blocks[block.index].terminator.successors
            guard followed < successors.count else {
                lastReachedFrom[block.index] = preorder.count - 1
                postorder.append(block)
                path.removeLast()
                continue
            }

            // Follow the next successor, and walk on from it the first time it is reached.
            path[path.count - 1].followed += 1
            let successor = successors[followed]
            edges.append((successor.index, block))
            guard reachedAt[successor.index] == Self.unreached else {
                hasLoops = hasLoops || lastReachedFrom[successor.index] == Self.unreached
                continue
            }
            reach(successor, from: &path)
        }

        predecessorGroups = BlockGroups(edges, groupCount: body.blocks.count)
    }

    /// How many blocks the function has, reached or not.
    var blockCount: Int { predecessorGroups.groupCount }

    /// The reached blocks that lead to `block`, in the order the walk followed their edges.
    func predecessors(of block: borrowing BlockID) -> ArraySlice<BlockID> {
        predecessorGroups[block.index]
    }

    /// Whether the walk reached `block` while it walked on from `ancestor`, so `ancestor` lies on the walk's path to
    /// `block`. A block is its own ancestor.
    func isAncestor(_ ancestor: consuming BlockID, of block: borrowing BlockID) -> Bool {
        let position = reachedAt[block.index]
        let index = ancestor.index
        return reachedAt[index] <= position && position <= lastReachedFrom[index]
    }

    /// Reaches `block`, and walks on from it at the end of `path`.
    private mutating func reach(_ block: consuming BlockID, from path: inout [(block: BlockID, followed: Int)]) {
        reachedAt[block.index] = preorder.count
        preorder.append(copy block)
        path.append((block, 0))
    }
}

/// The reached blocks in an order that keeps each loop's blocks together, header first. Otherwise each block comes
/// after those whose states flow into it: the blocks that lead to it going forward, and those it leads to going
/// backward. So the solver settles a loop before it carries the loop's state on. It takes time about linear in the
/// function, however deep its loops nest.
private struct LoopNestOrder {
    private(set) var blocks: [BlockID] = []

    /// The order of the blocks of `flowOrder`, which puts each after those whose states flow into it, leaving out the
    /// edges back to a loop's header. `loops` are the loops around them.
    init(_ flowOrder: borrowing [BlockID], around loops: borrowing InnermostLoops) {
        let blockCount = loops.header.count

        // Each loop's blocks, and at `blockCount` the blocks in no loop, in that order.
        let loopOfEachBlock = (copy flowOrder).map { block in
            (group: loops.header[block.index]?.index ?? blockCount, block: block)
        }
        let members = BlockGroups(loopOfEachBlock, groupCount: blockCount + 1)

        // Add the members of each loop in turn, from the blocks in no loop out, putting each loop's members in place
        // of its header, right after it. Each loop pending holds the position of its next member in `members`.
        var pending: [(loop: Int, next: Int)] = [(blockCount, members[blockCount].startIndex)]
        while let (loop, next) = pending.last {
            guard next < members[loop].endIndex else {
                pending.removeLast()
                continue
            }
            pending[pending.count - 1].next += 1
            let block = members[loop][next]
            blocks.append(block)
            if loops.isHeader[block.index] {
                pending.append((block.index, members[block.index].startIndex))
            }
        }
    }
}

/// The innermost loop around each reached block, found by Havlak's algorithm. It visits blocks from the last reached to
/// the first: one that an edge from below it leads back to heads a loop, which takes in every block that reaches that
/// edge without passing the header. A loop found already is taken in whole, which keeps the cost about linear.
private struct InnermostLoops {
    /// The header of the innermost loop around each block, indexed by `BlockID`, or nil for a block in no loop. A
    /// header's is the header of the loop around its own.
    private(set) var header: [BlockID?]
    /// Whether each block heads a loop, indexed by `BlockID`.
    private(set) var isHeader: [Bool]
    /// The block that stands for each block's outermost loop found so far, indexed by `BlockID`: itself until a loop
    /// takes it in, and otherwise the next block on the way to that loop's header.
    private var outermost: [BlockID]
    /// The blocks of the loop being found.
    private var members: LoopMembers
    /// The blocks that enter a loop past its header, each taken as the source of an edge into the header.
    private var entriesPastHeaders: PastHeaderEntries

    init(_ walk: borrowing DepthFirstWalk) {
        // Begin with no loop, where each block stands for itself.
        let blockCount = walk.blockCount
        header = Array(repeating: nil, count: blockCount)
        isHeader = Array(repeating: false, count: blockCount)
        outermost = (0..<blockCount).map { BlockID(index: $0) }
        members = LoopMembers(blockCount: blockCount)
        entriesPastHeaders = PastHeaderEntries(blockCount: blockCount)

        // Find the loop that each block heads, the inner loops before the outer.
        for block in walk.preorder.reversed() {
            takeInLoop(headedBy: block, in: walk)
        }
    }

    /// Takes the blocks of the loop that `candidate` heads into it, where an edge leads back to `candidate`, and marks
    /// `candidate` as a header. Each loop found already joins whole, through its outermost header.
    private mutating func takeInLoop(headedBy candidate: consuming BlockID, in walk: borrowing DepthFirstWalk) {
        members.begin(copy candidate)

        // The blocks that edges back to the candidate come from begin the loop.
        for source in walk.predecessors(of: candidate) where walk.isAncestor(copy candidate, of: source) {
            isHeader[candidate.index] = true
            let member = outermostLoop(of: source)
            if member != candidate {
                members.add(member)
            }
        }

        // The loop takes in each block that leads into a block of it, up to the header: those the walk didn't reach
        // from the member, and those taken as entering it past its own loop's header.
        var next = 0
        while next < members.blocks.count {
            let member = members.blocks[next]
            next += 1
            for entry in walk.predecessors(of: member) where !walk.isAncestor(member, of: entry) {
                takeIn(entry, toLoopOf: copy candidate, in: walk)
            }
            var pastHeader = entriesPastHeaders.first(into: member)
            while let (entry, position) = pastHeader {
                takeIn(entry, toLoopOf: copy candidate, in: walk)
                pastHeader = entriesPastHeaders.next(after: position)
            }
        }

        // Each member's innermost loop is this one, and the loop stands for the member from now on.
        for member in members.blocks {
            header[member.index] = copy candidate
            outermost[member.index] = copy candidate
        }
    }

    /// Takes the loop around `entry`, a block that leads into a member of the loop `candidate` heads, into that loop.
    private mutating func takeIn(
        _ entry: consuming BlockID,
        toLoopOf candidate: consuming BlockID,
        in walk: borrowing DepthFirstWalk
    ) {
        let outside = outermostLoop(of: entry)
        // A block the walk didn't reach from the header enters the loop past it, so the edge is taken as one into the
        // header, and the block stays outside the loop.
        guard walk.isAncestor(copy candidate, of: outside) else {
            entriesPastHeaders.add(outside, into: candidate)
            return
        }
        if outside != candidate {
            members.add(outside)
        }
    }

    /// The header of the outermost loop found so far that `block` lies in, or `block` itself where it lies in none.
    /// Each block on the way is set to point straight at it, so the next search for any of them is short.
    private mutating func outermostLoop(of block: consuming BlockID) -> BlockID {
        var root = copy block
        while outermost[root.index] != root {
            root = outermost[root.index]
        }

        var current = block
        while outermost[current.index] != root {
            let next = outermost[current.index]
            outermost[current.index] = root
            current = next
        }
        return root
    }
}

/// The blocks of the loop being found, each once, in the order it took them in. One serves every loop in turn, so
/// finding a loop allocates nothing once an earlier one has grown its storage.
private struct LoopMembers {
    private(set) var blocks: [BlockID] = []
    /// The header of the loop being found.
    private var loop: BlockID?
    /// The header of the last loop each block joined, indexed by `BlockID`, which tells whether this loop holds it.
    private var lastLoop: [BlockID?]

    init(blockCount: borrowing Int) {
        lastLoop = Array(repeating: nil, count: blockCount)
    }

    /// Begins the loop that `header` heads, with no blocks.
    mutating func begin(_ header: consuming BlockID) {
        blocks.removeAll(keepingCapacity: true)
        loop = header
    }

    /// Takes in `block`, unless the loop holds it already.
    mutating func add(_ block: consuming BlockID) {
        guard lastLoop[block.index] != loop else {
            return
        }
        lastLoop[block.index] = loop
        blocks.append(block)
    }
}

/// The blocks that enter a loop past its header, by header, all held in one array as a list for each header.
private struct PastHeaderEntries {
    /// Each block, with the position of the next in its header's list, or nil at the list's end.
    private var entries: [(block: BlockID, next: Int?)] = []
    /// The position of the last block added for each header, indexed by the header's `BlockID`.
    private var lastAdded: [Int?]

    init(blockCount: borrowing Int) {
        lastAdded = Array(repeating: nil, count: blockCount)
    }

    /// Adds `block` to those that enter the loop `header` heads.
    mutating func add(_ block: consuming BlockID, into header: borrowing BlockID) {
        entries.append((block, lastAdded[header.index]))
        lastAdded[header.index] = entries.count - 1
    }

    /// The last block added for `header`, and its position, or nil for a header with none.
    func first(into header: borrowing BlockID) -> (block: BlockID, position: Int)? {
        lastAdded[header.index].map { (entries[$0].block, $0) }
    }

    /// The block added before the one at `position` for the same header, and its position, or nil where none was.
    func next(after position: borrowing Int) -> (block: BlockID, position: Int)? {
        entries[position].next.map { (entries[$0].block, $0) }
    }
}
