import RayoIR

/// A block that runs `statements`, then ends in `terminator`.
func block(_ statements: Statement..., then terminator: Terminator) -> BasicBlock {
    BasicBlock(statements: statements, terminator: terminator)
}

extension BlockID {
    /// The block at `index`, which the IR's text names `bb` and the index, as in `bb1`.
    static func bb(_ index: Int) -> BlockID {
        BlockID(index: index)
    }
}

extension Terminator {
    /// A branch on the constant `true`, which the paths through a body take to either block.
    static func eitherWay(to then: BlockID, or otherwise: BlockID) -> Terminator {
        .branch(.constant(.bool(true)), then: then, otherwise: otherwise)
    }
}
