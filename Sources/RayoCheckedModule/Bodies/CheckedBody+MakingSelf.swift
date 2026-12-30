extension CheckedBody {
    /// The functions whose calls give the body's `self` its value, in the order the source calls them. Only an
    /// initializer's body has any, and a struct's has one for each `self.init`.
    public var functionsMakingSelf: [FunctionID] {
        var collector = MakingFunctions()
        walk(&collector)
        return collector.functions
    }
}

/// Collects the function that each statement which makes a body's `self` calls for the value.
private struct MakingFunctions: BodyVisitor, ~Copyable {
    private(set) var functions: [FunctionID] = []

    mutating func visit(_ statement: borrowing CheckedStmt) {
        if case .makeSelf(_, let value) = copy statement, case .call(.function(let id), _) = value.kind {
            functions.append(id)
        }
    }

    mutating func visit(_ expression: borrowing CheckedExpr) {}
}
