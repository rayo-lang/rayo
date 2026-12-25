import RayoIR

/// Statements that run on one edge from a block to a successor, such as the ends of the accesses live as the edge
/// leaves the block and not as it enters the successor.
struct EdgeStatements {
    var source: BlockID
    /// The edge's place among `source`'s successors.
    var edge: Int
    var target: BlockID
    var statements: [Statement]

    /// The statements that each edge out of `block`, a block of `body`, runs: those that `statements` makes for the
    /// edge's target, leaving out each edge it makes none for.
    static func leaving(
        _ block: consuming BlockID,
        of body: borrowing IRBody,
        _ statements: borrowing (BlockID) -> [Statement],
    ) -> [EdgeStatements] {
        body.blocks[block.index].terminator.successors.enumerated().compactMap { edge, target in
            let running = statements(target)
            guard !running.isEmpty else {
                return nil
            }
            return EdgeStatements(source: block, edge: edge, target: target, statements: running)
        }
    }

    /// Insert statements at the target's start when only one edge reaches it.
    /// Split the edge when other paths need to skip those statements.
    static func written(_ edges: consuming [EdgeStatements], into body: consuming IRBody) -> IRBody {
        guard !edges.isEmpty else {
            return consume body
        }

        let entries = incomingEdgeCounts(of: body)
        for edge in edges {
            if entries[edge.target.index] == 1 {
                body.blocks[edge.target.index].statements.insert(contentsOf: edge.statements, at: 0)
            } else {
                let block = BlockID(index: body.blocks.count)
                body.blocks.append(BasicBlock(statements: edge.statements, terminator: .goto(edge.target)))
                let terminator = body.blocks[edge.source.index].terminator
                body.blocks[edge.source.index].terminator = terminator.replacingSuccessor(at: edge.edge, with: block)
            }
        }
        return consume body
    }

    /// How many ways enter each block of `body`, by `BlockID`: the edges from every block, reached or not, and the
    /// function's entry, which enters the first block.
    private static func incomingEdgeCounts(of body: borrowing IRBody) -> [Int] {
        var counts = Array(repeating: 0, count: body.blocks.count)
        counts[0] = 1
        for block in body.blocks {
            for target in block.terminator.successors {
                counts[target.index] += 1
            }
        }
        return counts
    }
}
