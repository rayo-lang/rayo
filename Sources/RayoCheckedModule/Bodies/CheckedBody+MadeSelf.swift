extension CheckedBody {
    /// The functions whose calls make the body's `self`, in the order the source calls them. Only an initializer's body
    /// has any.
    public var selfMakers: [FunctionID] {
        var makers = SelfMakers()
        walk(&makers)
        return makers.functions
    }
}

/// Collects the function that each `self.init` of a body calls.
private struct SelfMakers: BodyVisitor, ~Copyable {
    private(set) var functions: [FunctionID] = []

    mutating func visit(_ statement: borrowing CheckedStmt) {
        if case .makeSelf(_, let value) = copy statement, case .call(.function(let id), _) = value.kind {
            functions.append(id)
        }
    }

    mutating func visit(_ expression: borrowing CheckedExpr) {}
}
