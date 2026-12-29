import RayoSyntax

/// What a branch of a `static if` does with the locals in scope around it, found from its syntax alone, so that code
/// no check reaches on this target still counts: the names it may read, those it assigns, and those it assigns whole
/// on every run through it.
///
/// A name is read wherever it stands but as the local a `=` assigns, or the local the assigned field or element lies
/// in, which the assignment stores to without reading. A name the branch declares names its own local from its
/// declaration to the end of the block that declares it, so its uses there are of no local around the branch.
struct BranchUses {
    /// A way that a run leaves the branch before its end.
    enum Exit {
        /// A `return`, which leaves the function.
        case function
        /// A `break` or a `continue` of a loop around the branch, which leaves the loop's pass.
        case pass
    }

    /// The names of locals around the branch that it may read.
    private(set) var read: Set<String> = []
    /// The names of locals around the branch that a `=` in it assigns, whole or in part, on some run through it.
    private(set) var assigned: Set<String> = []
    /// Those of `assigned` of which some `=` assigns only a field or an element.
    private(set) var assignedInPart: Set<String> = []
    /// The names of locals around the branch that a `=` assigns whole on every run that doesn't leave the branch
    /// first, each with the exits by which one may: a `=` among the branch's own statements, or those of an `unsafe`
    /// block among them. One inside an `if`, a loop or a `static if` is taken to run on some runs only, whatever its
    /// condition.
    private(set) var overwritten: [String: Set<Exit>] = [:]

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
            guard let local = addFinding(assigned: target, hiding: hidden), !hidden.contains(local) else {
                return
            }
            assigned.insert(local)
            let isWhole = target.unparenthesized.unqualifiedName != nil
            if !isWhole {
                assignedInPart.insert(local)
            }

            // The first assignment has the fewest exits before it.
            if runsWhole, isWhole, overwritten[local] == nil {
                overwritten[local] = exits
            }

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
        let expr = expression.unparenthesized
        if let name = expr.unqualifiedName?.text, !hidden.contains(name) {
            read.insert(name)
        }

        for child in expr.children {
            add(child, hiding: hidden)
        }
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

    /// Adds what finding `place`, the target of a `=`, reads: each index along it, but not the local it starts from.
    /// Gives the name of that local, or nil where the place lies in none, as the place a pointer points to doesn't.
    private mutating func addFinding(assigned place: Expr, hiding hidden: Set<String>) -> String? {
        switch place.unparenthesized.kind {
        case .name(.unqualified, let identifier):
            return identifier.text
        // A field lies in the local its base starts from. A `pointee` may be the place a pointer points to instead,
        // which reads the pointer to find it.
        case .name(.explicit(let base), let identifier) where identifier.text != "pointee":
            return addFinding(assigned: base, hiding: hidden)
        case .element(let base, let index):
            add(index, hiding: hidden)
            return addFinding(assigned: base, hiding: hidden)
        // Any other target reads what it names.
        default:
            add(place, hiding: hidden)
            return nil
        }
    }
}
