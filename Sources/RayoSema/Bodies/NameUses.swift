import RayoSyntax

/// The bare names that a guard or an arm's body uses, found from its syntax alone, since a match binds the names of its
/// patterns before it checks the code. No declaration in the code can take a name that a pattern binds. A name that is
/// called counts too, though the call finds a function of that name before a local.
struct NameUses {
    private(set) var names: Set<String> = []
    /// The target whose branch of a `static if` the code holds.
    private let target: Target

    init(of guardCondition: consuming Expr, for target: consuming Target) {
        self.target = target
        add(.expression(guardCondition))
    }

    init(of body: consuming Block, for target: consuming Target) {
        self.target = target
        add(.block(body))
    }

    /// Adds the names that `child` uses.
    private mutating func add(_ child: borrowing SyntaxChild) {
        switch copy child {
        case .expression(let expr):
            if let name = expr.unqualifiedName {
                names.insert(name.text)
            }
            expr.children.forEach { add($0) }
        case .block(let block):
            block.statements.forEach { add($0) }
        }
    }

    /// Adds the names that `statement` uses.
    private mutating func add(_ statement: borrowing Stmt) {
        // The branch taken is all that the code holds of a `static if`. The body's checker reports a condition that
        // fails.
        if case .staticIf(let staticIf) = statement.kind {
            if let taken = try? target.takenBranch(of: staticIf) {
                add(.block(taken))
            }
        } else {
            statement.children.forEach { add($0) }
        }
    }
}
