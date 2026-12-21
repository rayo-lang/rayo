public enum Terminator: Equatable, Sendable {
    case goto(BlockID)
    /// Continues in `then` when the Bool `condition` is true, and in `otherwise` when it is false.
    case branch(Operand, then: BlockID, otherwise: BlockID)
    /// Each distinct integer selects a block. All other values take the last edge.
    case switchInt(Operand, cases: [SwitchTarget], otherwise: BlockID)
    /// Leaves the function with the operand as its result, or with none when the function returns Void.
    case `return`(Operand?)
    /// Ends a block that no path reaches, such as the end of a function every path through which returns.
    case unreachable

    /// The value that selects a successor or leaves the function.
    public var operand: Operand? {
        switch self {
        case .branch(let condition, _, _),
            .switchInt(let condition, _, _):
            condition
        case .return(let result):
            result
        case .goto,
            .unreachable:
            nil
        }
    }

    /// The blocks that a run can continue in.
    public var successors: Successors {
        switch self {
        case .goto(let target):
            Successors(target)
        case .branch(_, let then, let otherwise):
            Successors(then, otherwise)
        case .switchInt(_, let targets, let fallback):
            Successors(targets, otherwise: fallback)
        case .return,
            .unreachable:
            Successors()
        }
    }

    /// The terminator with the successor at `index` among its successors replaced by `block`.
    public func replacingSuccessor(at index: consuming Int, with block: consuming BlockID) -> Terminator {
        precondition(successors.indices.contains(index))
        return switch self {
        case .goto:
            .goto(block)
        case .branch(let condition, let then, let otherwise):
            index == 0 ? .branch(condition, then: block, otherwise: otherwise)
                : .branch(condition, then: then, otherwise: block)
        case .switchInt(let operand, let targets, let fallback):
            redirect(operand, targets, fallback, edge: index, to: block)
        case .return,
            .unreachable:
            preconditionFailure("an exit has no successor")
        }
    }

    private func redirect(
        _ operand: consuming Operand,
        _ targets: consuming [SwitchTarget],
        _ fallback: consuming BlockID,
        edge: borrowing Int,
        to block: consuming BlockID,
    ) -> Terminator {
        if edge == targets.count {
            return .switchInt(operand, cases: targets, otherwise: block)
        }
        targets[edge].block = consume block
        return .switchInt(operand, cases: consume targets, otherwise: fallback)
    }
}
