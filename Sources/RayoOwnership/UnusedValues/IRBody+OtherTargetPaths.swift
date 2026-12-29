import RayoCheckedModule
import RayoIR

extension IRBody {
    /// The body with a way into each path that a run on another target takes from it, which runs as code of the body,
    /// or nil where there is no such path. `types` holds the program's structs. The body's own blocks, locals and
    /// accesses keep their IDs.
    ///
    /// It says what the values in the body come to on every target at once, and never runs.
    func runningOtherTargetPaths(types: borrowing TypeTable) -> IRBody? {
        var running = self
        for index in blocks.indices {
            running.branchToOtherTargetPaths(from: BlockID(index: index), types: types)
        }
        return running.blocks.count > blocks.count ? running : nil
    }

    /// Ends `block` at each path that leaves it, and goes on from there either in the path or in the rest of the block.
    private mutating func branchToOtherTargetPaths(from block: consuming BlockID, types: borrowing TypeTable) {
        let whole = blocks[block.index]
        var statements: [Statement] = []
        for statement in whole.statements {
            guard case .leaveOnOtherTarget(let path) = statement else {
                statements.append(statement)
                continue
            }

            // Go on in a block for the path, or in one for what follows. No analysis asks what picks one.
            let leaving = add(self.block(running: path, types: types))
            let rest = add(BasicBlock(statements: [], terminator: .unreachable))
            let choice = Terminator.branch(.constant(.bool(true)), then: rest, otherwise: leaving)
            blocks[block.index] = BasicBlock(statements: statements, terminator: choice)
            (block, statements) = (rest, [])
        }
        blocks[block.index] = BasicBlock(statements: statements, terminator: whole.terminator)
    }

    /// Adds `block` to the body, and returns its ID.
    private mutating func add(_ block: consuming BasicBlock) -> BlockID {
        blocks.append(block)
        return BlockID(index: blocks.count - 1)
    }

    /// A block that does what `path` does.
    private mutating func block(running path: borrowing OtherTargetPath, types: borrowing TypeTable) -> BasicBlock {
        // Give each place a new value, which destroys the old one. A temporary stands for the value, which no code here
        // computes.
        var statements: [Statement] = []
        for place in path.overwritten {
            let value = LocalID(index: locals.count)
            locals.append(.temporary(place.type(in: self, types: types)))
            let moved = Operand.move(Place(root: .local(value)), at: path.range)
            statements += [
                .destroy(Destruction(of: place, when: .always, at: path.range)),
                .compute(destination: Destination(place, at: path.range), value: .operand(moved), range: path.range),
            ]
        }

        // Then end the scopes that the path leaves.
        return BasicBlock(statements: statements + path.ending, terminator: path.terminator)
    }
}
