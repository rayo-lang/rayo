import RayoIR

/// Carries a dataflow analysis's state through a function's blocks until the state at each block's boundary settles:
/// at its entry going forward, and at its exit going backward.
struct DataflowSolver<State: DataflowState> {
    private let body: IRBody
    private let effects: BodyEffects
    /// What the state needs to know of the function.
    private let function: State.Function
    private let direction: DataflowDirection
    /// The blocks that some path from the entry reaches, in the order the solver carries their states through them.
    private let order: [BlockID]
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

    /// Carries the state through `body` as `solve(from:through:knowing:)` does, reading the effects of `body` and the
    /// orders of its blocks from `effects`, so that the analyses of one body can share one build of both.
    static func solve(
        from start: consuming State,
        through body: consuming IRBody,
        effects: consuming BodyEffects,
        knowing function: consuming State.Function,
    ) -> DataflowResults<State> {
        var solver = DataflowSolver(from: start, through: body, effects: copy effects, knowing: copy function)
        solver.settle { _, state, effects in state.apply(effects.all, in: function) }
        return DataflowResults(
            effects: effects,
            function: function,
            boundaryStates: solver.boundaryStates,
            blocks: solver.order
        )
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
        boundaryStates = Array(repeating: nil, count: body.blocks.count)
        addsNothing = Array(repeating: false, count: body.blocks.count)

        // Take the order to visit a block in once its state changes.
        let orders = effects.orders
        order = orders.blocks(going: direction)

        // The walk begins at the function's entry going forward, and at the exit of each reached block going
        // backward, so that a loop that no path leaves has a state too.
        switch direction {
        case .forward:
            boundaryStates[0] = start
            pending = WorkQueue(order, blockCount: body.blocks.count)

        // The first visits, in postorder, gather in each loop's header what its blocks hand back to it, the inner loops
        // before the outer. The later visits carry what each header gathered into its loop, the outer loops before the
        // inner. So a block needs about two visits, however deep it lies.
        case .backward:
            for block in orders.postorder {
                boundaryStates[block.index] = copy start
                addsNothing[block.index] = true
            }
            pending = WorkQueue(order, firstVisits: orders.postorder, blockCount: body.blocks.count)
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
                for next in effects.orders.predecessors(of: block) {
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
