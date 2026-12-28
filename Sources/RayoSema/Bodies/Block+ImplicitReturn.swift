import RayoSyntax

/// The value a function's body returns with no `return` written.
extension Block {
    /// The expression that gives a function with this body its result type where its declaration gives none, or nil
    /// where the function returns Void. An `if`, a `when` or an `unsafe` block gives none, since it is as often a
    /// statement, and code that calls its own function in a branch then needs no result type. A `consume` gives none
    /// either, since as a statement it destroys the value.
    var expressionGivingResultType: Expr? {
        guard let expression = singleExpression, !expression.isBranchingOrUnsafeBlock, destroyedPlace == nil else {
            return nil
        }
        return expression
    }

    /// The place whose value the body destroys, where a `consume` of it, with no parentheses around it, is all the body
    /// holds, or nil where the body holds anything else.
    var destroyedPlace: Expr? {
        guard case .consume(let place)? = singleExpression?.kind else {
            return nil
        }
        return place
    }

    /// The expression whose value a function with this body returns, where it returns one, or nil where the body's
    /// statements say what it returns. `reachability` follows the body's runs.
    func implicitReturn(following reachability: borrowing Reachability) -> Expr? {
        // A body of several statements says what it returns.
        guard let expression = singleExpression else {
            return nil
        }

        // An `if`, a `when` or an `unsafe` block has a value only where some run gets through it and ends in one.
        guard expression.isBranchingOrUnsafeBlock else {
            return expression
        }
        guard expression.endsInValue, reachability.canComplete(expression) else {
            return nil
        }
        return expression
    }
}

private extension Block {
    /// Whether the block's last statement is an expression that gives the block a value.
    var endsInValue: Bool {
        lastExpression?.endsInValue ?? false
    }
}

private extension Expr {
    /// Whether the expression is an `if`, a `when` or an `unsafe` block, with no parentheses around it.
    var isBranchingOrUnsafeBlock: Bool {
        switch kind {
        case .if, .when, .unsafeBlock:
            true
        default:
            false
        }
    }

    /// Whether some block of an `if`, a `when` or an `unsafe` block ends in a value, as any other expression does. An
    /// `if` with no `else` has none, since its condition may fail.
    var endsInValue: Bool {
        switch kind {
        case .if(let ifExpr):
            if let otherwise = ifExpr.otherwise {
                ifExpr.then.endsInValue || otherwise.endsInValue
            } else {
                false
            }
        case .when(let match):
            match.arms.contains { $0.body.endsInValue }
        case .unsafeBlock(let unsafeBlock):
            unsafeBlock.block.endsInValue
        default:
            true
        }
    }
}
