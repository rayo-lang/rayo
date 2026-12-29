import RayoCheckedModule
import RayoSource
import RayoSyntax

/// A place as its syntax names it.
struct NamedPlace: Equatable {
    /// A part of the value that a place holds.
    enum Part: Equatable {
        case field(String)
        /// An array's element, at the index that the source writes, or nil where code works it out.
        case element(UInt64?)
    }

    /// The bare name that the place starts from.
    let name: String
    /// How the code uses that name, which decides what it stands for.
    var use = NameUse.ordinary
    /// The parts that lead from there to the place, the outermost first.
    var parts: [Part] = []
    /// Whether a read is of what finding the place reads alone, which is a pointer on the way to it, and not of the
    /// value there.
    var isOnlyFound = false
}

/// What code does with the names in scope around it, found from its syntax alone, so that code which no check reaches
/// on this target still counts. What each name stands for is left to a lookup.
///
/// A name that the code declares names its own local from its declaration to the end of the block that declares it, so
/// its uses there are of nothing around the code.
struct NameUses {
    /// The steps that a run may take through the code, in order.
    private(set) var steps: [RunStep<NamedPlace>] = []
    /// The target whose runs the steps are of, or nil for a run on any target.
    private let target: Target?

    /// The names that the code uses.
    var names: Set<String> {
        var names: Set<String> = []
        RunStep.forEachUse(in: steps) { step in
            switch step {
            case .read(let place, _),
                .assign(let place, _):
                names.insert(place.name)
            case .choice,
                .loop,
                .jump:
                break
            }
        }
        return names
    }

    /// What `branch` does where it runs on `target`, or on any target where that is nil.
    init(of branch: borrowing Block, on target: consuming Target? = nil) {
        self.target = target
        add(copy branch, hiding: [])
    }

    init(of condition: borrowing Expr) {
        target = nil
        add(copy condition, hiding: [])
    }

    /// The steps that `add` adds, which the code after doesn't always take.
    private mutating func gathering(_ add: (inout NameUses) -> Void) -> [RunStep<NamedPlace>] {
        // Set the steps so far aside.
        var around: [RunStep<NamedPlace>] = []
        swap(&steps, &around)
        add(&self)

        // Go on from them.
        swap(&steps, &around)
        return around
    }
}

// MARK: - Statements

private extension NameUses {
    /// Adds what `block` does, where `hidden` holds the names that blocks around it, inside the code, declare.
    mutating func add(_ block: Block, hiding hidden: Set<String>) {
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

    /// Adds what `statement`, which declares nothing, does, where `hidden` holds the names the code declares there.
    mutating func add(_ statement: Stmt, hiding hidden: Set<String>) {
        switch statement.kind {
        // The place is found before the value is computed. A `=` then stores there, and any other assignment reads the
        // place first, so what it stores leaves nothing unread.
        case .assign(let target, let assignment, let value):
            let place = addFinding(target, hiding: hidden)
            add(value, hiding: hidden)
            if let place {
                let range = target.location
                steps.append(assignment == .assign ? .assign(place, at: range) : .read(place, at: range))
            }

        case .staticIf(let staticIf):
            addTaken(staticIf, hiding: hidden)
        case .forStmt(let loop):
            add(loop, hiding: hidden)
        case .whileStmt(let condition, let body):
            let test = gathering { $0.add(condition, hiding: hidden) }
            let pass = gathering { $0.add(body, hiding: hidden) }
            steps.append(.loop(test: test, alwaysHolds: Reachability.alwaysHolds(condition), body: pass))

        // A `return` leaves once it has made its value.
        case .returnStmt(let value):
            if let value {
                add(value, hiding: hidden)
            }
            steps.append(.jump(.return))
        case .breakStmt:
            steps.append(.jump(.break))
        case .continueStmt:
            steps.append(.jump(.continue))

        default:
            for child in statement.children {
                add(child, hiding: hidden)
            }
        }
    }

    /// Adds what the branch of `staticIf` that the target takes does, or any branch where no target is given or a
    /// condition can't be tested. The conditions read the target, and never a local.
    mutating func addTaken(_ staticIf: StaticIf<Block>, hiding hidden: Set<String>) {
        guard let target, let branches = try? target.branches(of: staticIf) else {
            let ways = staticIf.branches.map { branch in gathering { $0.add(branch, hiding: hidden) } }
            steps.append(.choice(ways + [[]]))
            return
        }
        if let taken = branches.taken {
            add(taken, hiding: hidden)
        }
    }

    /// Adds what `loop` does, which declares its name for its condition and its body.
    mutating func add(_ loop: ForLoop, hiding hidden: Set<String>) {
        // The subject runs once, before the first pass.
        add(loop.subject, hiding: hidden)

        // A jump in the `where` condition is of this loop, as one in the body is.
        let inside = hidden.union([loop.name.text])
        let pass = gathering { uses in
            if let condition = loop.condition {
                uses.add(condition, hiding: inside)
                uses.addSometimes { $0.add(loop.body, hiding: inside) }
            } else {
                uses.add(loop.body, hiding: inside)
            }
        }
        steps.append(.loop(test: [], alwaysHolds: false, body: pass))
    }

    /// Adds the steps that `add` adds as ones that only some runs take.
    mutating func addSometimes(_ add: (inout NameUses) -> Void) {
        let steps = gathering(add)
        if !steps.isEmpty {
            self.steps.append(.choice([steps, []]))
        }
    }

    /// Adds what `child` does, where `hidden` holds the names the code declares there.
    mutating func add(_ child: SyntaxChild, hiding hidden: Set<String>) {
        switch child {
        case .expression(let expr):
            add(expr, hiding: hidden)
        case .block(let block):
            add(block, hiding: hidden)
        }
    }
}

// MARK: - Expressions

private extension NameUses {
    /// Adds what `expression` does, where `hidden` holds the names the code declares there.
    mutating func add(_ expression: Expr, hiding hidden: Set<String>) {
        let expr = expression.unparenthesized
        switch expr.kind {
        // A name reads the place it leads to, as far as that lies in a local.
        case .name(.unqualified, _),
            .name(.explicit, _),
            .element:
            if let place = addFinding(expr, hiding: hidden) {
                steps.append(.read(place, at: expr.location))
            }
        case .call(let callee, let arguments):
            add(callOf: callee, passing: arguments, hiding: hidden)

        // The right operand of `&&` and `||` runs on some runs only.
        case .binary(.and, let left, let right),
            .binary(.or, let left, let right):
            add(left, hiding: hidden)
            addSometimes { $0.add(right, hiding: hidden) }
        case .if(let ifExpr):
            add(ifExpr.condition, hiding: hidden)
            let then = gathering { $0.add(ifExpr.then, hiding: hidden) }
            let otherwise = gathering { uses in
                if let block = ifExpr.otherwise {
                    uses.add(block, hiding: hidden)
                }
            }
            steps.append(.choice([then, otherwise]))
        case .when(let match):
            add(match, hiding: hidden)

        default:
            for child in expr.children {
                add(child, hiding: hidden)
            }
        }
    }

    /// Adds what a call of `callee` with `arguments` does. It finds each place that it lends in turn, and reads what
    /// they hold once it has every argument. An argument with no mark may be copied before the next one is made, so it
    /// is read where it stands.
    mutating func add(callOf callee: Expr, passing arguments: [Argument], hiding hidden: Set<String>) {
        var lent = [addCallee(callee, hiding: hidden)]
        for argument in arguments {
            lent.append(addArgument(argument.value, hiding: hidden))
        }
        steps += lent.compactMap { $0 }
    }

    /// Adds what naming `callee`, what a call calls, does, and gives the read that the call then makes. A call skips
    /// locals to find a function, so a bare name counts even where the code declares a local of the name.
    mutating func addCallee(_ callee: Expr, hiding hidden: Set<String>) -> RunStep<NamedPlace>? {
        switch callee.kind {
        case .name(.unqualified, let identifier):
            return .read(NamedPlace(name: identifier.text, use: .call), at: callee.location)
        // A method may read all of its receiver.
        case .name(.explicit, _):
            return addFinding(callee, hiding: hidden).map { .read($0, at: callee.location) }
        default:
            add(callee, hiding: hidden)
            return nil
        }
    }

    /// Adds what making `argument` does, and gives the read of the place it lends, where it lends one.
    mutating func addArgument(_ argument: Expr, hiding hidden: Set<String>) -> RunStep<NamedPlace>? {
        let expr = argument.unparenthesized
        switch expr.kind {
        case .unsafe(let inner):
            return addArgument(inner, hiding: hidden)
        case .reference(let lent),
            .mutableReference(let lent):
            return addFinding(lent, hiding: hidden).map { .read($0, at: lent.location) }
        default:
            add(expr, hiding: hidden)
            return nil
        }
    }

    /// Adds what `match` does. The patterns of an arm bind their names for its guard and its body.
    mutating func add(_ match: WhenExpr, hiding hidden: Set<String>) {
        add(match.subject, hiding: hidden)

        // A run may test each arm before it takes one.
        let bodies = match.arms.map { arm in
            let bound = arm.patterns.flatMap { $0.patternNames() }.filter(\.isBound).map(\.identifier.text)
            let inside = hidden.union(bound)
            addSometimes { uses in
                for test in arm.patterns + (arm.condition.map { [$0] } ?? []) {
                    uses.add(test, hiding: inside)
                }
            }
            return gathering { $0.add(arm.body, hiding: inside) }
        }
        steps.append(.choice(bodies))
    }

    /// Adds what finding the place that `expression` names reads, such as a pointer or an index on the way, and gives
    /// the place. Gives nil where it starts from no name around the code, as a part of a call's result doesn't.
    mutating func addFinding(_ expression: Expr, hiding hidden: Set<String>) -> NamedPlace? {
        let place = addWay(to: expression, hiding: hidden).flatMap { hidden.contains($0.name) ? nil : $0 }
        if var place, case .field = place.parts.last {
            place.isOnlyFound = true
            steps.append(.read(place, at: expression.location))
        }
        return place
    }

    /// Adds what finding the place that `expression` names reads, but for a pointer that its last field leads through,
    /// and gives the place, or nil where it starts from no name.
    private mutating func addWay(to expression: Expr, hiding hidden: Set<String>) -> NamedPlace? {
        let expr = expression.unparenthesized
        switch expr.kind {
        case .name(.unqualified, let identifier):
            return NamedPlace(name: identifier.text)
        case .name(.explicit(let base), let identifier):
            var place = addWay(to: base, hiding: hidden)
            place?.parts.append(.field(identifier.text))
            return place
        case .element(let base, let index):
            // A pointer to the elements is read before the index is computed.
            var element = addWay(to: base, hiding: hidden)
            element?.parts.append(.element(index.writtenIndex))
            if var found = element, !hidden.contains(found.name) {
                found.isOnlyFound = true
                steps.append(.read(found, at: base.location))
            }
            add(index, hiding: hidden)
            return element
        default:
            add(expr, hiding: hidden)
            return nil
        }
    }
}

private extension Expr {
    /// The index that the expression writes as a literal, or nil where it doesn't.
    var writtenIndex: UInt64? {
        guard case .intLiteral(.narrow(let value)) = unparenthesized.kind else {
            return nil
        }
        return value
    }
}
