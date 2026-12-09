internal import RayoIR

/// A function body with each loop unrolled up to a bound: a graph with no cycles, whose nodes are the body's blocks,
/// each once for each pass of the loops around it. A path through it is a path through the body that runs no loop
/// more than the bound's times; an edge that would run one more is cut, and the verifier checks that no run takes it.
struct UnrolledBody: Sendable {
    /// One pass through a block: the block, and how many times each loop around it, from the outermost, has gone back
    /// to its header.
    struct Node: Hashable, Sendable {
        var block: BlockID
        var passes: [Int]
    }

    /// Where an edge out of a node leads.
    enum Edge: Hashable, Sendable {
        /// To the node, which comes later in `order`.
        case node(Int)
        /// Back to the header of a loop that has run the bound's times already.
        case cut(header: BlockID)
    }

    /// The nodes, in an order that puts each after every node with an edge to it.
    private(set) var order: [Node] = []
    /// For each node of `order`, where an edge to each of its block's successors leads, in the successors' order.
    private(set) var edges: [[Edge]] = []

    init(_ body: IRBody, bound: Int) {
        let loops = LoopNest(of: body)
        var found: [Node] = []
        var index: [Node: Int] = [:]
        var successors: [[Edge]] = []

        // Find every node the entry reaches, and the edges out of each.
        var unvisited = [Node(block: BlockID(index: 0), passes: [])]
        index[unvisited[0]] = 0
        found.append(unvisited[0])
        successors.append([])
        while let node = unvisited.popLast() {
            let position = index[node]!
            for target in body.blocks[node.block.index].terminator.successors {
                let next = Self.node(after: node, at: target, in: loops)
                guard next.passes.allSatisfy({ $0 <= bound }) else {
                    successors[position].append(.cut(header: target))
                    continue
                }
                if index[next] == nil {
                    index[next] = found.count
                    found.append(next)
                    successors.append([])
                    unvisited.append(next)
                }
                successors[position].append(.node(index[next]!))
            }
        }

        (order, edges) = Self.sorted(found, successors)
    }

    /// The node an edge from `node` to `target` reaches. Each loop around both keeps its count, but the one whose
    /// header the edge goes back to, which counts one more pass, and each loop the edge enters starts at none.
    private static func node(after node: Node, at target: BlockID, in loops: LoopNest) -> Node {
        let sourceLoops = loops.enclosing[node.block.index]
        let targetLoops = loops.enclosing[target.index]
        let passes = targetLoops.enumerated().map { depth, header in
            guard depth < sourceLoops.count, sourceLoops[depth] == header else { return 0 }
            return node.passes[depth] + (header == target ? 1 : 0)
        }
        return Node(block: target, passes: passes)
    }

    /// `nodes` in an order that puts each after every node with an edge to it, and `edges` renumbered to match.
    private static func sorted(_ nodes: [Node], _ edges: [[Edge]]) -> (order: [Node], edges: [[Edge]]) {
        var incoming = [Int](repeating: 0, count: nodes.count)
        for case .node(let target) in edges.joined() { incoming[target] += 1 }

        // Take each node once every edge to it has been taken, starting from the entry, which none reaches.
        var sorted: [Int] = []
        var ready = [0]
        while let position = ready.popLast() {
            sorted.append(position)
            for case .node(let target) in edges[position] {
                incoming[target] -= 1
                if incoming[target] == 0 { ready.append(target) }
            }
        }

        var renumbered = [Int](repeating: 0, count: nodes.count)
        for (newPosition, oldPosition) in sorted.enumerated() { renumbered[oldPosition] = newPosition }
        let order = sorted.map { nodes[$0] }
        let newEdges = sorted.map { position in
            edges[position].map { edge -> Edge in
                guard case .node(let target) = edge else { return edge }
                return .node(renumbered[target])
            }
        }
        return (order, newEdges)
    }
}
