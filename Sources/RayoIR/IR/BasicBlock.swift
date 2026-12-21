public struct BasicBlock: Equatable, Sendable {
    public var statements: [Statement]
    public var terminator: Terminator

    public init(statements: consuming [Statement], terminator: consuming Terminator) {
        self.statements = statements
        self.terminator = terminator
    }

    /// Lends `visit` each effect of each statement in turn, then each of the terminator's.
    /// A check that reads the effects once walks them so, since the walk builds no array of them.
    public func forEachEffect(_ visit: borrowing (Effect) -> Void) {
        for statement in statements {
            statement.forEachEffect(visit)
        }
        terminator.forEachEffect(visit)
    }
}
