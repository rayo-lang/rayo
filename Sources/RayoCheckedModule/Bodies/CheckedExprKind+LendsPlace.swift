extension CheckedExprKind {
    /// Whether an expression of this kind lends a place: it is one that its position lends, or an `if`, a match or a
    /// block that gives such a place on some path, worked out from its parts' own answers.
    var lendsPlace: Bool {
        switch self {
        case .place(_, let use):
            use == .lend
        case .if(_, let then, let otherwise):
            then.value?.lendsPlace == true || otherwise.value?.lendsPlace == true
        case .match(let match):
            match.arms.contains { $0.body.value?.lendsPlace == true }
        case .block(_, let value):
            value?.lendsPlace == true
        case .integerLiteral,
            .floatLiteral,
            .boolLiteral,
            .copy,
            .consume,
            .arrayCount,
            .discriminant,
            .unary,
            .binary,
            .shortCircuit,
            .call,
            .arrayLiteral,
            .filledArray:
            false
        }
    }
}
