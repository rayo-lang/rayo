import RayoSyntax

/// The value a function's body returns with no `return` written.
extension Block {
    /// The expression whose value a function with this body returns, which is the body's only statement, or nil where
    /// the body returns no value by itself. `declaresResult` says whether the function's declaration gives a result
    /// type, and `reachability` follows the body's runs.
    func implicitReturn(
        declaresResult: consuming Bool,
        following reachability: borrowing Reachability
    ) -> Expr? {
        // A body of several statements says what it returns.
        guard let expression = singleExpression else {
            return nil
        }

        // An `if`, a `when` or an `unsafe` block is as often a statement, so it returns its value only from a function
        // that declares a result. Code that calls its own function in a branch then needs no result type.
        guard expression.isBranchingOrUnsafeBlock else {
            return expression
        }
        guard declaresResult, expression.endsInValue, reachability.canComplete(expression) else {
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
