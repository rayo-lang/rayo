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
    /// A way that a run leaves the branch before its end.
    enum Exit {
        /// A `return`, which leaves the function.
        case function
        /// A `break` or a `continue` of a loop around the branch, which leaves the loop's pass.
        case pass
    }

    /// An assignment that every run of the branch makes, but for one that leaves the branch first.
    struct Overwrite {
        /// How many assignments stand before it in the branch.
        let order: Int
        /// The exits that stand before it, by which a run may leave the branch first.
        let exits: Set<Exit>
    }

    /// The names from around the branch that it may read.
    private(set) var read: Set<String> = []
    /// The bare names that the branch may call. A call skips locals to find a function, so one counts even where the
    /// branch declares a local of the name.
    private(set) var called: Set<String> = []
    /// The places around the branch that a `=` in it assigns, on some run through it, each with how many assignments
    /// stand before its first in the branch.
    private(set) var assigned: [AssignedPlace: Int] = [:]
    /// The places around the branch that a `=` assigns whole on every run that doesn't leave the branch first, each
    /// with the first such `=`: one among the branch's own statements, or those of an `unsafe` block among them. One
    /// inside an `if`, a loop or a `static if` is taken to run on some runs only, whatever its condition.
    private(set) var overwritten: [AssignedPlace: Overwrite] = [:]

    /// The names that the code reads or calls.
    var readOrCalled: Set<String> {
        read.union(called)
    }

    /// How many assignments the code added so far makes to places around the branch.
    private var assignmentCount = 0
    /// The exits that the code added so far holds, by which a run may leave the branch before it reaches the code
    /// added next.
    private var exits: Set<Exit> = []
    /// How many of the branch's own loops hold the code being added. A `break` or a `continue` in one of them stays in
    /// the branch.
    private var ownLoopDepth = 0

    init(of branch: Block) {
        add(branch, hiding: [], runsWhole: true)
    }

    init(of condition: borrowing Expr) {
        add(copy condition, hiding: [])
    }

    /// Adds what `block` does, where `hidden` holds the names that blocks around it, inside the branch, declare, and
    /// `runsWhole` says whether every run through the branch runs the whole block.
    private mutating func add(_ block: Block, hiding hidden: Set<String>, runsWhole: Bool) {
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
                add(statement, hiding: hidden, runsWhole: runsWhole)
            }
        }
    }

    /// Adds what `statement`, which declares nothing, does, where `hidden` holds the names the branch declares there,
    /// and `runsWhole` says whether every run through the branch runs the statement.
    private mutating func add(_ statement: Stmt, hiding hidden: Set<String>, runsWhole: Bool) {
        switch statement.kind {
        case .assign(let target, .assign, let value):
            add(value, hiding: hidden)
            guard let place = addFinding(assigned: target, hiding: hidden), !hidden.contains(place.name) else {
                return
            }
            addAssignment(to: place, onEveryRun: runsWhole)

        // An `unsafe` block's statements run wherever the block does.
        case .expression(let expression):
            if case .unsafeBlock(let unsafeBlock) = expression.kind {
                add(unsafeBlock.block, hiding: hidden, runsWhole: runsWhole)
            } else {
                add(expression, hiding: hidden)
            }

        // A `static if`'s conditions read the target, and never a local.
        case .staticIf(let staticIf):
            for branch in staticIf.branches {
                add(branch, hiding: hidden, runsWhole: false)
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
            exits.insert(.function)
        case .breakStmt,
            .continueStmt:
            if ownLoopDepth == 0 {
                exits.insert(.pass)
            }

        default:
            for child in statement.children {
                add(child, hiding: hidden)
            }
        }
    }

    /// Adds an assignment to `place`, where `runsAlways` says whether every run through the branch that doesn't leave
    /// it first makes the assignment. The first assignment to a place has the fewest exits and assignments before it.
    private mutating func addAssignment(to place: AssignedPlace, onEveryRun runsAlways: Bool) {
        // Note where the place is first assigned.
        assigned[place] = assigned[place] ?? assignmentCount

        // Note where it is first assigned whole on every run.
        if runsAlways, place.isWhole, overwritten[place] == nil {
            overwritten[place] = Overwrite(order: assignmentCount, exits: exits)
        }
        assignmentCount += 1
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
        add(body, hiding: hidden, runsWhole: false)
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
        add(arm.body, hiding: inside, runsWhole: false)
    }

    /// Adds what `child` does, where `hidden` holds the names the branch declares there. A block that an expression or
    /// a statement holds runs on some runs only, as an `if`'s or a loop's does.
    private mutating func add(_ child: SyntaxChild, hiding hidden: Set<String>) {
        switch child {
        case .expression(let expr):
            add(expr, hiding: hidden)
        case .block(let block):
            add(block, hiding: hidden, runsWhole: false)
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
