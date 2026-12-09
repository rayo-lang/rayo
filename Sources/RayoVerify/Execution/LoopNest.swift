internal import RayoIR

/// The loops of a function body: each a header that dominates its blocks, which a back edge from inside returns to.
/// Lowering builds every loop from a `while`, which it enters only at its header, so the graph is reducible, and two
/// loops are either nested or apart.
struct LoopNest: Sendable {
    /// For each block, the headers of the loops it lies in, from the outermost to the innermost.
    private(set) var enclosing: [[BlockID]]

    init(of body: IRBody) {
        let dominators = Self.dominators(of: body)
        var members: [BlockID: Set<Int>] = [:]

        // Each edge to a block that dominates its source closes a loop at that block, which holds every block that
        // reaches the source without passing the header.
        for (source, block) in body.blocks.enumerated() {
            guard let dominating = dominators[source] else { continue }
            for target in block.terminator.successors where dominating.contains(target.index) {
                let loop = Self.blocks(reaching: source, before: target, in: body)
                members[target, default: [target.index]].formUnion(loop)
            }
        }

        // A block's loops nest, so the ones holding more blocks lie further out.
        let loops = members.sorted { $0.value.count > $1.value.count }
        enclosing = body.blocks.indices.map { index in loops.filter { $0.value.contains(index) }.map(\.key) }
    }

    /// For each block that the entry reaches, the blocks that every path from the entry to it passes, itself among
    /// them; nil for a block the entry doesn't reach.
    private static func dominators(of body: IRBody) -> [Set<Int>?] {
        let reached = reachable(in: body)
        let all = Set(reached)
        var dominators: [Set<Int>?] = body.blocks.indices.map { reached.contains($0) ? all : nil }
        dominators[0] = [0]
        let predecessors = self.predecessors(in: body)

        // Narrow each block's set to what all its predecessors' sets share, until no set changes.
        var changed = true
        while changed {
            changed = false
            for index in reached where index != 0 {
                let shared = predecessors[index].compactMap { dominators[$0] }.reduce(all) { $0.intersection($1) }
                let narrowed = shared.union([index])
                if narrowed != dominators[index] {
                    dominators[index] = narrowed
                    changed = true
                }
            }
        }
        return dominators
    }

    /// The blocks the entry reaches, in the order a search from it finds them.
    private static func reachable(in body: IRBody) -> [Int] {
        var found: [Int] = []
        var seen: Set<Int> = []
        var unvisited = [0]
        while let index = unvisited.popLast() {
            guard seen.insert(index).inserted else { continue }
            found.append(index)
            unvisited += body.blocks[index].terminator.successors.map(\.index)
        }
        return found
    }

    /// For each block, the blocks whose terminators may continue in it.
    private static func predecessors(in body: IRBody) -> [[Int]] {
        var predecessors: [[Int]] = body.blocks.map { _ in [] }
        for (source, block) in body.blocks.enumerated() {
            for target in block.terminator.successors { predecessors[target.index].append(source) }
        }
        return predecessors
    }

    /// The blocks that reach `source` by edges that never leave `header`, which bounds the search.
    private static func blocks(reaching source: Int, before header: BlockID, in body: IRBody) -> Set<Int> {
        let predecessors = self.predecessors(in: body)
        var found: Set<Int> = [header.index]
        var unvisited = [source]
        while let index = unvisited.popLast() {
            guard found.insert(index).inserted else { continue }
            unvisited += predecessors[index]
        }
        return found
    }
}
