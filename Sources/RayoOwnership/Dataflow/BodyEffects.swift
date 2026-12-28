import RayoIR

/// The effects of every statement and terminator of a function's body, and the orders to go through its blocks in,
/// built once for all the dataflow analyses of the body. The effects lie in one array, and each block's are a view into
/// it, so reading them copies none.
struct BodyEffects {
    /// The effects of each block's statements and then its terminator, block after block.
    private let effects: [Effect]
    /// Where the effects of each statement and terminator begin in `effects`, in the same order, and then where the
    /// last of them ends.
    private let crossingStarts: [Int]
    /// Where each block's statements and terminator begin in `crossingStarts`, indexed by `BlockID`, and then where
    /// the last block's end.
    private let blockStarts: [Int]
    /// The orders in which an analysis goes through the body's blocks.
    let orders: BlockOrders

    /// The effects of `body`, and the orders of its blocks.
    init(_ body: borrowing IRBody) {
        self.init(
            body,
            ofStatement: { $0.appendEffects(to: &$1) },
            ofTerminator: { $0.appendEffects(to: &$1) },
        )
    }

    /// The effects of `body` that `isKept` keeps, for an analysis that nothing else in the body concerns, and the
    /// orders of its blocks.
    init(_ body: borrowing IRBody, keeping isKept: (Effect) -> Bool) {
        self.init(
            body,
            ofStatement: { $1 += $0.effects.filter(isKept) },
            ofTerminator: { $1 += $0.effects.filter(isKept) },
        )
    }

    /// The effects of `body` that `ofStatement` and `ofTerminator` append for each statement and terminator in turn.
    private init(
        _ body: borrowing IRBody,
        ofStatement appendEffects: (borrowing Statement, inout [Effect]) -> Void,
        ofTerminator appendTerminatorEffects: (borrowing Terminator, inout [Effect]) -> Void,
    ) {
        var effects: [Effect] = []
        var crossingStarts: [Int] = []
        var blockStarts: [Int] = []
        for block in body.blocks {
            blockStarts.append(crossingStarts.count)
            for statement in block.statements {
                crossingStarts.append(effects.count)
                appendEffects(statement, &effects)
            }
            crossingStarts.append(effects.count)
            appendTerminatorEffects(block.terminator, &effects)
        }

        // The end of the last crossing closes the last block, as the start of the next one closes each other block.
        blockStarts.append(crossingStarts.count)
        crossingStarts.append(effects.count)

        self.effects = effects
        self.crossingStarts = crossingStarts
        self.blockStarts = blockStarts
        orders = BlockOrders(body)
    }

    /// The effects of `block`'s statements and terminator.
    subscript(block: BlockID) -> BlockEffects {
        let crossings = blockStarts[block.index]...blockStarts[block.index + 1]
        return BlockEffects(effects, startingAt: crossingStarts[crossings])
    }
}
