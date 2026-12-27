import RayoIR

/// Carries a dataflow analysis's state through a function's blocks until the state at each block's boundary settles:
/// at its entry going forward, and at its exit going backward.
struct DataflowSolver<State: DataflowState> {
    private let body: IRBody
    private let effects: BodyEffects
    /// What the state needs to know of the function.
    private let function: State.Function
    private let direction: DataflowDirection
    private let order: BlockOrder
    /// The state at each block's boundary so far, indexed by `BlockID`; nil for a block that no state has reached yet,
    /// or that no path from the entry reaches.
    private var boundaryStates: [State?]
    /// Whether each block's boundary state is still the start of a backward walk, which adds nothing to a merge,
    /// indexed by `BlockID`.
    private var addsNothing: [Bool]
    /// The blocks whose boundary state has changed since the solver last carried it through them.
    private var pending: WorkQueue

    /// Carries the state through `body` from `start`, and returns the settled states. The walk begins on entry to the
    /// function going forward. Going backward, `start` is the state at the exit of every block, which the states of
    /// the paths out of the block merge into: so it is the state at the function's exits, and it must add nothing to
    /// a merge. `function` is what the state needs to know of `body`.
    static func solve(
        from start: consuming State,
        through body: consuming IRBody,
        knowing function: consuming State.Function,
    ) -> DataflowResults<State> {
        solve(from: start, through: body, effects: BodyEffects(body), knowing: function)
    }

    /// Carries the state through `body` as `solve(from:through:knowing:)` does, reading the effects of `body` from
    /// `effects`, so that the analyses of one body can share one build of them.
    static func solve(
        from start: consuming State,
        through body: consuming IRBody,
        effects: consuming BodyEffects,
        knowing function: consuming State.Function,
    ) -> DataflowResults<State> {
        var solver = DataflowSolver(from: start, through: body, effects: copy effects, knowing: copy function)
        solver.settle { _, state, effects in state.apply(effects.all, in: function) }
        return DataflowResults(effects: effects, function: function, boundaryStates: solver.boundaryStates)
    }

    /// Carries the state through `body` as `solve(from:through:effects:knowing:)` does, but has `cross` take it across
    /// each block, given the block and its effects, from the block's boundary in the state's direction to its other
    /// end. The last time `cross` crosses a block, the state is the one the block settles on, since a block whose
    /// boundary state changes waits to be crossed again.
    static func solve(
        from start: consuming State,
        through body: consuming IRBody,
        effects: consuming BodyEffects,
        knowing function: consuming State.Function,
        crossingEachBlock cross: borrowing (BlockID, inout State, BlockEffects) -> Void,
    ) {
        var solver = DataflowSolver(from: start, through: body, effects: effects, knowing: function)
        solver.settle(crossingEachBlock: cross)
    }

    private init(
        from start: consuming State,
        through body: consuming IRBody,
        effects: consuming BodyEffects,
        knowing function: consuming State.Function
    ) {
        self.body = body
        self.effects = effects
        self.function = function
        direction = start.direction
        order = BlockOrder(body)
        boundaryStates = Array(repeating: nil, count: body.blocks.count)
        addsNothing = Array(repeating: false, count: body.blocks.count)

        // Find the order to visit a block in once its state changes.
        let nestOrder = LoopNestOrder(order, going: direction)

        // The walk begins at the function's entry going forward, and at the exit of each reached block going
        // backward, so that a loop that no path leaves has a state too.
        switch direction {
        case .forward:
            boundaryStates[0] = start
            pending = WorkQueue(nestOrder.blocks, blockCount: body.blocks.count)

        // The first visits, in postorder, gather in each loop's header what its blocks hand back to it, the inner loops
        // before the outer. The later visits carry what each header gathered into its loop, the outer loops before the
        // inner. So a block needs about two visits, however deep it lies.
        case .backward:
            for block in order.postorder {
                boundaryStates[block.index] = copy start
                addsNothing[block.index] = true
            }
            pending = WorkQueue(nestOrder.blocks, firstVisits: order.postorder, blockCount: body.blocks.count)
        }
    }

    /// Carries each pending block's state through it with `cross` to the blocks it flows into, until no boundary state
    /// changes.
    private mutating func settle(crossingEachBlock cross: borrowing (BlockID, inout State, BlockEffects) -> Void) {
        while let block = pending.pop() {
            // A block that no state has reached yet has nothing to hand on.
            guard var state = boundaryStates[block.index] else {
                continue
            }
            cross(block, &state, effects[block])

            // The state flows into the block's successors going forward, and into the reached blocks that lead to it
            // going backward.
            switch direction {
            case .forward:
                for next in body.blocks[block.index].terminator.successors {
                    handOn(state, to: next)
                }
            case .backward:
                for next in order.predecessors(of: block) {
                    handOn(state, to: next)
                }
            }
        }
    }

    /// Merges `state` into the state at `block`'s boundary, and has the solver carry it through `block` again where
    /// that adds to it.
    private mutating func handOn(_ state: consuming State, to block: borrowing BlockID) {
        if merge(state, intoBoundaryOf: block) {
            pending.push(block)
        }
    }

    /// Merges `state` into the state at `block`'s boundary, and returns whether that changed it.
    private mutating func merge(_ state: consuming State, intoBoundaryOf block: borrowing BlockID) -> Bool {
        // The first state to come to a block is kept as it is. A start that adds nothing gives way to it with no look
        // at either, since the two may share nothing even where they are equal.
        guard let previous = boundaryStates[block.index], !addsNothing[block.index] else {
            boundaryStates[block.index] = state
            addsNothing[block.index] = false
            return true
        }

        // A merge that dropped part of either state could swing back and forth forever, so it stops the solver
        // here, in debug builds, rather than there.
        let merged = previous.merged(with: state)
        assert(
            merged.merged(with: previous) == merged && merged.merged(with: state) == merged,
            "a dataflow merge must only grow a block's state",
        )

        guard merged != previous else {
            return false
        }
        boundaryStates[block.index] = merged
        return true
    }
}

/// Blocks waiting their turn, each at most once at a time, handed out earliest in the solver's order first. The first
/// visit to each block may follow an order of its own.
private struct WorkQueue {
    private let order: [BlockID]
    /// The position in `order` of each block, indexed by `BlockID`; `outsideOrder` for a block it leaves out.
    private let positions: [Int]

    /// The blocks to hand out once each before any in `heap`, in the order to do so.
    private let firstVisits: [BlockID]
    /// How many of `firstVisits` have been handed out.
    private var firstVisitsMade = 0

    /// The positions of the other waiting blocks, as a binary heap whose root is the earliest.
    private var heap: [Int]
    /// Whether the block at each position is waiting.
    private var isWaiting: [Bool]

    private static var outsideOrder: Int { -1 }

    /// A queue of `order`, every block of it waiting, from a function of `blockCount` blocks. `firstVisits` is empty,
    /// or holds the same blocks in the order to hand each out for the first time, before any is handed out again.
    init(_ order: consuming [BlockID], firstVisits: consuming [BlockID] = [], blockCount: borrowing Int) {
        // Record where each block lies in the order.
        var positions = Array(repeating: Self.outsideOrder, count: blockCount)
        for (position, block) in order.enumerated() {
            positions[block.index] = position
        }

        // Every block waits in the heap, which positions in increasing order already form, unless its first visit is
        // still to come.
        heap = firstVisits.isEmpty ? Array(order.indices) : []
        isWaiting = Array(repeating: true, count: order.count)

        self.order = order
        self.positions = positions
        self.firstVisits = firstVisits
    }

    /// Adds `block`, unless it is already waiting.
    mutating func push(_ block: borrowing BlockID) {
        let position = positions[block.index]
        precondition(position != Self.outsideOrder, "the solver hands on states only to blocks of its order")
        guard !isWaiting[position] else {
            return
        }
        isWaiting[position] = true

        // Sift the new position up past each parent that comes after it.
        var child = heap.count
        heap.append(position)
        while child > 0, heap[(child - 1) / 2] > heap[child] {
            heap.swapAt(child, (child - 1) / 2)
            child = (child - 1) / 2
        }
    }

    /// Takes the next of the first visits, or, once they are all made, the waiting block that comes first in the order.
    /// Returns nil when no block is waiting.
    mutating func pop() -> BlockID? {
        guard firstVisitsMade < firstVisits.count else {
            return popEarliest()
        }
        let block = firstVisits[firstVisitsMade]
        firstVisitsMade += 1
        isWaiting[positions[block.index]] = false
        return block
    }

    /// Takes the block in the heap that comes first in the order, or returns nil when the heap is empty.
    private mutating func popEarliest() -> BlockID? {
        guard let first = heap.first else {
            return nil
        }
        isWaiting[first] = false

        // Move the last position to the root, and sift it down past each child that comes before it.
        let last = heap.removeLast()
        if !heap.isEmpty {
            heap[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1
                guard left < heap.count else {
                    break
                }
                let right = left + 1
                let earlier = right < heap.count && heap[right] < heap[left] ? right : left
                guard heap[earlier] < heap[parent] else {
                    break
                }
                heap.swapAt(parent, earlier)
                parent = earlier
            }
        }
        return order[first]
    }
}

/// The blocks of a function that some path from its entry reaches, in the orders a depth-first walk from the entry
/// reaches and leaves them. It records where the walk reached each block, so whether one block lies below another in
/// the walk is a lookup.
private struct BlockOrder {
    /// The reached blocks, each after the blocks it leads to, except along an edge back to a block whose walk is
    /// still under way, such as a loop's header.
    private(set) var postorder: [BlockID] = []
    /// The reached blocks in the order the walk reaches them.
    private(set) var preorder: [BlockID] = []
    /// The reached blocks that lead to each block, grouped by `BlockID`, each group in the order the walk followed
    /// their edges.
    private var predecessorGroups = BlockGroups()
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

    /// The order, going in `direction`, of the blocks that `order` reached.
    init(_ order: borrowing BlockOrder, going direction: consuming DataflowDirection) {
        let loops = InnermostLoops(order)
        let blockCount = order.blockCount

        // Postorder puts each block after those it leads to, and its reverse after those that lead to it, leaving out
        // the edges back to a loop's header.
        let flowOrder = switch direction {
        case .forward:
            Array(order.postorder.reversed())
        case .backward:
            order.postorder
        }

        // Each loop's blocks, and at `blockCount` the blocks in no loop, in that order.
        let loopOfEachBlock = flowOrder.map { block in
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

    init(_ order: borrowing BlockOrder) {
        let blockCount = order.blockCount
        header = Array(repeating: nil, count: blockCount)
        isHeader = Array(repeating: false, count: blockCount)
        outermost = (0..<blockCount).map { BlockID(index: $0) }
        members = LoopMembers(blockCount: blockCount)
        entriesPastHeaders = PastHeaderEntries(blockCount: blockCount)

        for block in order.preorder.reversed() {
            takeInLoop(headedBy: block, in: order)
        }
    }

    /// Takes the blocks of the loop that `candidate` heads into it, where an edge leads back to `candidate`, and marks
    /// `candidate` as a header. Each loop found already joins whole, through its outermost header.
    private mutating func takeInLoop(headedBy candidate: consuming BlockID, in order: borrowing BlockOrder) {
        members.begin(copy candidate)

        // The blocks that edges back to the candidate come from begin the loop.
        for source in order.predecessors(of: candidate) where order.isAncestor(copy candidate, of: source) {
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
            for entry in order.predecessors(of: member) where !order.isAncestor(member, of: entry) {
                takeIn(entry, toLoopOf: copy candidate, in: order)
            }
            var pastHeader = entriesPastHeaders.first(into: member)
            while let (entry, position) = pastHeader {
                takeIn(entry, toLoopOf: copy candidate, in: order)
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
        in order: borrowing BlockOrder
    ) {
        let outside = outermostLoop(of: entry)
        // A block the walk didn't reach from the header enters the loop past it, so the edge is taken as one into the
        // header, and the block stays outside the loop.
        guard order.isAncestor(copy candidate, of: outside) else {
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
