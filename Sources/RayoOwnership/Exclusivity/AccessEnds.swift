import RayoIR

/// Writes the end of each access of a function into its body, after the last point on each path where it is held:
/// live, and begun on every path there. Where a path that never began an access joins one where a value still depends
/// on it, the access ends on the way into the join, since no end may run on a path that has nothing to end.
enum AccessEnds {
    /// `body` with the end of each access written into it, where `held` says where each block holds the accesses, or is
    /// nil for a block that no path reaches.
    static func written(into body: consuming IRBody, held: borrowing [HeldAccesses?]) -> IRBody {
        var edges: [EdgeStatements] = []
        for (index, blockHeld) in held.enumerated() {
            // A block that no path reaches begins no access that runs.
            guard let blockHeld else {
                continue
            }

            // An edge ends the accesses held before the block's terminator that aren't held where its target begins.
            edges += EdgeStatements.leaving(BlockID(index: index), of: body) { target in
                guard let entered = held[target.index] else {
                    preconditionFailure("a path that reaches a block reaches each block it goes on to")
                }
                return ends(of: blockHeld.beforeTerminator.ids(notIn: entered.atEntry).reversed())
            }

            // Insert ends only after reading the original statement indices.
            body.blocks[index] = endingInside(body.blocks[index], held: blockHeld)
        }
        return EdgeStatements.written(consume edges, into: consume body)
    }

    /// `block` with the end of each access that stops being held at one of its statements, or at its terminator
    /// where that leaves the function, written in after it.
    private static func endingInside(_ block: borrowing BasicBlock, held: borrowing HeldAccesses) -> BasicBlock {
        var statements: [Statement] = []
        for (statement, ending) in zip(block.statements, held.endingAfter) {
            statements.append(statement)
            statements += ends(of: ending)
        }

        // A terminator that leaves the function ends every access still held, such as one a value that the
        // terminator reads depends on, just before it goes, since no code after it can.
        if block.terminator.successors.isEmpty {
            statements += ends(of: held.beforeTerminator.ids.reversed())
        }
        return BasicBlock(statements: statements, terminator: block.terminator)
    }

    /// The statements that end `accesses`, the highest-numbered first, so that accesses end in the reverse of the
    /// order lowering numbers them as it begins them.
    private static func ends(of accesses: consuming [AccessID]) -> [Statement] {
        accesses.map(Statement.end)
    }
}
