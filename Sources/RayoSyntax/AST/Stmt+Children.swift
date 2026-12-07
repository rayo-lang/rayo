extension Stmt {
    /// The expressions and blocks the statement holds directly, in source order.
    /// A traversal that follows where a run goes, such as the checker's reachability, names each form that changes
    /// it, and walks every other form's children.
    public var children: [SyntaxChild] {
        switch kind {
        case .declaration(_, let bindings): bindings.compactMap { $0.value.map(SyntaxChild.expression) }
        case .assign(let target, _, let value): [.expression(target), .expression(value)]
        case .drop(let value), .expression(let value), .returnStmt(let value?): [.expression(value)]
        case .ifStmt(let ifExpr): ifExpr.children
        case .whileStmt(let condition, let body): [.expression(condition), .block(body)]
        case .unsafeBlock(let unsafeBlock): [.block(unsafeBlock.block)]
        case .staticIf(let staticIf):
            (staticIf.condition.map { [.expression($0)] } ?? []) + [.block(staticIf.then)]
                + (staticIf.otherwise.map { [.block($0)] } ?? [])
        case .breakStmt, .continueStmt, .returnStmt(nil), .error: []
        }
    }
}
