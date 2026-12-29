import RayoCheckedModule
import RayoSource
import RayoSyntax

/// A place that a `=` assigns, as its syntax names it.
struct AssignedPlace: Hashable {
    /// The bare name that the place starts from.
    let name: String
    /// The names of the fields that lead from there to the place, the outermost first.
    var fields: [String] = []
    /// Whether the assignment replaces all that the place holds, rather than only an element of it or a part of one.
    var isWhole = true
}

/// What a branch of a `static if` does with the names in scope around it, found from its syntax alone, so that code
/// no check reaches on this target still counts: the names it may read, those it calls, and the places it assigns,
/// on some run or on every run through it. What each name stands for is left to a lookup.
///
/// A name is read wherever it stands but as a call's callee, or as the start of the place a `=` assigns, which the
/// assignment stores to without reading. A name the branch declares names its own local from its declaration to the
/// end of the block that declares it, so its uses there are of nothing around the branch.
struct BranchUses {
    /// A place in the branch where a run leaves it before its end.
    struct Exit {
        let jump: OtherTargetExit.Jump
        /// Where the source writes the jump.
        let range: SourceLocation
        /// The places that a `=` assigns whole on every run that comes to the exit, as `overwritten` holds them.
        let overwritten: [AssignedPlace: Int]
    }

    /// What holds of every run that comes to a point of the branch.
    private struct Path {
        /// The places around the branch that a `=` assigns whole on the way, each with how many assignments stand
        /// before its first in the branch.
        var overwritten: [AssignedPlace: Int] = [:]
        /// Whether a `return`, a `break` or a `continue` leaves the branch on the way, so that no run comes here.
        var hasLeft = false
    }

    /// The names from around the branch that it may read.
    private(set) var read: Set<String> = []
    /// The bare names that the branch may call. A call skips locals to find a function, so one counts even where the
    /// branch declares a local of the name.
    private(set) var called: Set<String> = []
    /// The places around the branch that a `=` in it assigns, on some run through it, each with how many assignments
    /// stand before its first in the branch.
    private(set) var assigned: [AssignedPlace: Int] = [:]
    /// Where runs leave the branch before its end. An exit is left out where an earlier one that jumps to the same code
    /// hands on all that it does.
    private(set) var exits: [Exit] = []

    /// The places around the branch that a `=` assigns whole on every run that comes to its end, each with how many
    /// assignments stand before its first in the branch. A `=` inside an `if`, a loop or a `static if` is taken to run
    /// on some runs only, whatever the condition.
    var overwritten: [AssignedPlace: Int] {
        path.overwritten
    }

    /// Whether some run may come to the branch's end.
    var reachesEnd: Bool {
        !path.hasLeft
    }

    /// The names that the code reads or calls.
    var readOrCalled: Set<String> {
        read.union(called)
    }

    /// How many assignments the code added so far makes to places around the branch.
    private var assignmentCount = 0
    /// What holds of every run that comes to the code added next.
    private var path = Path()
    /// How many of the branch's own loops hold the code being added. A `break` or a `continue` in one of them stays in
    /// the branch.
    private var ownLoopDepth = 0

    init(of branch: Block) {
        add(branch, hiding: [])
    }

    init(of condition: borrowing Expr) {
        add(copy condition, hiding: [])
    }

    /// Adds what `block`, which only some of the runs that come to it run, does, where `hidden` holds the names that
    /// blocks around it, inside the branch, declare.
    private mutating func addSometimesRun(_ block: Block, hiding hidden: Set<String>) {
        // What holds inside the block doesn't hold of the runs that skip it.
        let pathAround = path
        add(block, hiding: hidden)
        path = pathAround
    }

    /// Adds what `block`, which every run that comes to it runs, does, where `hidden` holds the names that blocks
    /// around it, inside the branch, declare.
    private mutating func add(_ block: Block, hiding hidden: Set<String>) {
        var hidden = hidden
        for statement in block.statements {
            switch statement.kind {
            // A binding's value is read before it declares its name, which a later binding's value may read.
            case .declaration(_, let bindings):
                for binding in bindings {
                    if let value = binding.value {
                        add(value, hiding: hidden)
                    }
                    hidden.insert(binding.name)
                }
            case .error(let boundNames):
                hidden.formUnion(boundNames)
            default:
                add(statement, hiding: hidden)
            }
        }
    }

    /// Adds what `statement`, which declares nothing, does, where `hidden` holds the names the branch declares there.
    private mutating func add(_ statement: Stmt, hiding hidden: Set<String>) {
        switch statement.kind {
        case .assign(let target, .assign, let value):
            add(value, hiding: hidden)
            guard let place = addFinding(assigned: target, hiding: hidden), !hidden.contains(place.name) else {
                return
            }
            addAssignment(to: place)

        // An `unsafe` block's statements run wherever the block does.
        case .expression(let expression):
            if case .unsafeBlock(let unsafeBlock) = expression.kind {
                add(unsafeBlock.block, hiding: hidden)
            } else {
                add(expression, hiding: hidden)
            }

        // A `static if`'s conditions read the target, and never a local.
        case .staticIf(let staticIf):
            for branch in staticIf.branches {
                addSometimesRun(branch, hiding: hidden)
            }

        // A `for` loop declares its name for its condition and its body.
        case .forStmt(let loop):
            add(loop.subject, hiding: hidden)
            addPass(testing: loop.condition, running: loop.body, hiding: hidden.union([loop.name.text]))

        // A jump in a `while` loop's condition is of the loop around it.
        case .whileStmt(let condition, let body):
            add(condition, hiding: hidden)
            addPass(testing: nil, running: body, hiding: hidden)

        // A `return` leaves the branch once it has made its value.
        case .returnStmt(let value):
            if let value {
                add(value, hiding: hidden)
            }
            addExit(by: .return, at: statement.location)
        case .breakStmt:
            if ownLoopDepth == 0 {
                addExit(by: .break, at: statement.location)
            }
        case .continueStmt:
            if ownLoopDepth == 0 {
                addExit(by: .continue, at: statement.location)
            }

        default:
            for child in statement.children {
                add(child, hiding: hidden)
            }
        }
    }

    /// Adds an assignment to `place`.
    private mutating func addAssignment(to place: AssignedPlace) {
        // Note where the place is first assigned.
        assigned[place] = assigned[place] ?? assignmentCount

        // Note where it is first assigned whole on the way to the code after.
        if place.isWhole, path.overwritten[place] == nil {
            path.overwritten[place] = assignmentCount
        }
        assignmentCount += 1
    }

    /// Adds `jump`, which the source writes at `range` and which leaves the branch.
    private mutating func addExit(by jump: OtherTargetExit.Jump, at range: SourceLocation) {
        // An earlier exit hands on all that this one does where each assignment on its way is on the way here too.
        let overwritten = path.overwritten
        let isCovered = path.hasLeft || exits.contains { earlier in
            earlier.jump == jump && earlier.overwritten.allSatisfy { overwritten[$0.key] == $0.value }
        }
        if !isCovered {
            exits.append(Exit(jump: jump, range: range, overwritten: overwritten))
        }

        // No run comes to the code after.
        path.hasLeft = true
    }

    /// Adds what a pass of one of the branch's own loops does, which runs `body` where `condition`, if it has one,
    /// holds, and where `hidden` holds the names the branch declares in the pass.
    private mutating func addPass(testing condition: Expr?, running body: Block, hiding hidden: Set<String>) {
        // Count the loop while its code is added.
        ownLoopDepth += 1
        defer {
            ownLoopDepth -= 1
        }

        // Add the condition before the body it runs.
        if let condition {
            add(condition, hiding: hidden)
        }
        addSometimesRun(body, hiding: hidden)
    }

    /// Adds what `expr` does, where `hidden` holds the names the branch declares there.
    private mutating func add(_ expression: Expr, hiding hidden: Set<String>) {
        // A call finds its callee's name as no other use does.
        let expr = expression.unparenthesized
        switch expr.kind {
        case .call(let callee, let arguments) where callee.unqualifiedName != nil:
            if let name = callee.unqualifiedName?.text {
                called.insert(name)
            }
            for argument in arguments {
                add(argument.value, hiding: hidden)
            }
        case .name(.unqualified, let identifier):
            if !hidden.contains(identifier.text) {
                read.insert(identifier.text)
            }
        case .when(let match):
            add(match.subject, hiding: hidden)
            for arm in match.arms {
                add(arm, hiding: hidden)
            }

        default:
            for child in expr.children {
                add(child, hiding: hidden)
            }
        }
    }

    /// Adds what `arm` of a `when` does, where `hidden` holds the names the branch declares there. The arm's patterns
    /// bind their names for its guard and its body.
    private mutating func add(_ arm: WhenExpr.Arm, hiding hidden: Set<String>) {
        // Hide the names that the patterns bind.
        let bound = arm.patterns.flatMap { $0.patternNames() }.filter(\.isBound).map(\.identifier.text)
        let inside = hidden.union(bound)

        // Add each part of the arm in source order.
        for pattern in arm.patterns {
            add(pattern, hiding: inside)
        }
        if let condition = arm.condition {
            add(condition, hiding: inside)
        }
        addSometimesRun(arm.body, hiding: inside)
    }

    /// Adds what `child` does, where `hidden` holds the names the branch declares there. A block that an expression or
    /// a statement holds runs on some runs only, as an `if`'s or a loop's does.
    private mutating func add(_ child: SyntaxChild, hiding hidden: Set<String>) {
        switch child {
        case .expression(let expr):
            add(expr, hiding: hidden)
        case .block(let block):
            addSometimesRun(block, hiding: hidden)
        }
    }

    /// Adds what finding `target`, which a `=` assigns, reads: each index along it, but not the name it starts from.
    /// Gives the place it assigns, the array where it assigns an element or a part of one. Gives nil where the target
    /// starts from no name, as the place a pointer points to doesn't.
    private mutating func addFinding(assigned target: Expr, hiding hidden: Set<String>) -> AssignedPlace? {
        switch target.unparenthesized.kind {
        case .name(.unqualified, let identifier):
            return AssignedPlace(name: identifier.text)
        // A field lies in its base, and a field of an element in the array that holds the element. A `pointee` may be
        // the place a pointer points to instead, which reads the pointer to find it.
        case .name(.explicit(let base), let identifier) where identifier.text != "pointee":
            guard var place = addFinding(assigned: base, hiding: hidden) else {
                return nil
            }
            if place.isWhole {
                place.fields.append(identifier.text)
            }
            return place
        case .element(let base, let index):
            add(index, hiding: hidden)
            guard var array = addFinding(assigned: base, hiding: hidden) else {
                return nil
            }
            array.isWhole = false
            return array
        // Any other target reads what it names.
        default:
            add(target, hiding: hidden)
            return nil
        }
    }
}
