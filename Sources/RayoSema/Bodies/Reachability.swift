import RayoSource
import RayoSyntax

/// Where a run of a function body can go, worked out from its syntax and its target alone, so a statement that fails to
/// check still counts for what it does. Only the forms that change where a run goes are told apart; every other form
/// completes, and leaves a loop, as its parts do. It keeps whether a run gets past each `if` and each `when` it has
/// worked out.
final class Reachability {
    /// The machine the body is compiled for, which decides the branch each `static if` takes.
    private let target: Target
    /// Whether a run can go on past each `if` and each `when` worked out so far, by the range of its condition or its
    /// subject, which no two of them share. Each one whose branch is checked for its value asks about those nested in
    /// it, so each is worked out once.
    private var completesPast: [SourceLocation: Bool] = [:]

    init(target: Target) {
        self.target = target
    }

    /// Whether a run can reach the end of `block`.
    func canComplete(_ block: Block) -> Bool {
        block.statements.allSatisfy(canComplete)
    }

    /// Whether `condition`, a loop's condition, is true on every test and has no effect of its own, so that only a
    /// `break` leaves the loop. Only the literal `true` is taken to hold always.
    static func alwaysHolds(_ condition: Expr) -> Bool {
        if case .boolLiteral(true) = condition.unparenthesized.kind {
            true
        } else {
            false
        }
    }

    /// Whether a run can go on past `statement`.
    private func canComplete(_ statement: borrowing Stmt) -> Bool {
        switch statement.kind {
        // A `return`, a `break` and a `continue` go elsewhere.
        case .returnStmt, .breakStmt, .continueStmt:
            return false

        // A statement that failed to parse may have been one that goes elsewhere, so no missing `return` is reported
        // after it.
        case .error:
            return false

        // A `static if` completes as the branch the target takes does. One with a condition that fails is a statement
        // that failed.
        case .staticIf(let staticIf):
            return takenStatements(of: staticIf)?.allSatisfy(canComplete) ?? false

        // A loop completes once its condition fails, and one whose condition always holds only where a `break` leaves
        // it.
        case .whileStmt(let condition, let body):
            if Self.alwaysHolds(condition) {
                return breaks(body)
            }
            return canComplete(condition)

        // A `for` loop may run no pass, so it completes once its subject does.
        case .forStmt(let loop):
            return canComplete(loop.subject)

        // Any other statement completes once the values it evaluates do.
        default:
            return statement.children.allSatisfy(canComplete)
        }
    }

    /// Whether a run can go on past an `if` or a `when` that picks a branch by `choice`, its condition or its subject,
    /// where `completesAfterChoice` works out from its branches whether a run that gets past `choice` can.
    private func canComplete(
        choosingBy choice: borrowing Expr,
        then completesAfterChoice: () -> Bool,
    ) -> Bool {
        // Give the answer worked out before.
        if let completes = completesPast[choice.location] {
            return completes
        }

        // A condition or a subject that can't complete leaves before any branch runs.
        let completes = canComplete(choice) && completesAfterChoice()
        completesPast[choice.location] = completes
        return completes
    }

    /// Whether a run can go on past `expression`, which it can't where an `if` or a `when` it evaluates can't.
    func canComplete(_ expression: borrowing Expr) -> Bool {
        let expr = expression.unparenthesized
        return switch expr.kind {
        // An `if` completes where a run gets through a branch, or goes on without one where there is no `else`.
        case .if(let ifExpr):
            canComplete(choosingBy: ifExpr.condition) {
                canComplete(ifExpr.then) || ifExpr.otherwise.map(canComplete) ?? true
            }
        // A `when` completes where a run gets through an arm.
        case .when(let match):
            canComplete(choosingBy: match.subject) {
                match.arms.contains { canComplete($0.body) }
            }
        // `&&` and `||` evaluate their right operand on some runs only, so their left operand decides.
        case .binary(.and, let left, _),
            .binary(.or, let left, _):
            canComplete(left)
        // Every other expression evaluates each of its operands.
        default:
            expr.children.allSatisfy(canComplete)
        }
    }

    /// Whether a run can go on past `child`, a part of a statement or an expression that evaluates it whole.
    private func canComplete(_ child: SyntaxChild) -> Bool {
        switch child {
        case .expression(let expr):
            canComplete(expr)
        case .block(let block):
            canComplete(block)
        }
    }

    /// The statements of the branch of `staticIf` that the target takes, none where it takes none, or nil where a
    /// condition fails.
    private func takenStatements(of staticIf: StaticIf<Block>) -> [Stmt]? {
        // The body's checker reports a condition that fails, so reachability, which only follows the body's runs,
        // reports nothing.
        guard let branches = try? target.branches(of: staticIf) else {
            return nil
        }
        return branches.taken?.statements ?? []
    }

    /// Whether a `break` in `block`, outside any loop nested in it, leaves the loop the block belongs to.
    private func breaks(_ block: Block) -> Bool {
        block.statements.contains(where: breaks)
    }

    /// Whether a `break` in `statement`, outside any loop nested in it, leaves the loop the statement belongs to.
    private func breaks(_ statement: Stmt) -> Bool {
        switch statement.kind {
        // A `break` leaves the loop.
        case .breakStmt:
            true
        // A loop's condition runs outside the loop, but a `break` in its body leaves the nested loop.
        case .whileStmt(let condition, _):
            breaks(condition)
        // So does a `for` loop's subject, but its `where` condition runs inside it.
        case .forStmt(let loop):
            breaks(loop.subject)
        // A `static if` leaves the loop where the branch the target takes does. One with a condition that fails is a
        // statement that failed.
        case .staticIf(let staticIf):
            takenStatements(of: staticIf)?.contains(where: breaks) ?? false
        // Any other statement leaves the loop where one of its parts does. A statement that failed to parse has none,
        // so it is taken to leave no loop, the loop isn't taken to complete, and no missing `return` is reported
        // after it.
        default:
            statement.children.contains(where: breaks)
        }
    }

    /// Whether a `break` in a branch of an `if` inside `expr` leaves the loop the expression belongs to.
    private func breaks(_ expr: Expr) -> Bool {
        expr.unparenthesized.children.contains(where: breaks)
    }

    /// Whether a `break` in `child`, outside any loop nested in it, leaves the loop the child belongs to.
    private func breaks(_ child: SyntaxChild) -> Bool {
        switch child {
        case .expression(let expr):
            breaks(expr)
        case .block(let block):
            breaks(block)
        }
    }
}
