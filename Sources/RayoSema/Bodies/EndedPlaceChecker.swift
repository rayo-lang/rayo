import RayoCheckedModule
import RayoDiagnostics
import RayoSource

/// Reports each place that a block lends to code after the block, though the block ends the value in it. The value is a
/// local's of the block, a part of one, or a temporary's that a `when` in the block holds. A name for a part of
/// another place ends when that place does.
///
/// It goes over a checked body once, and knows how deep in the body's blocks it is. A place that ends in a deeper block
/// than the code that takes it lies in ended storage, since only a block's value leads from the one to the other.
struct EndedPlaceChecker: ~Copyable {
    /// What an expression gives.
    private enum Given {
        /// A value of its own, which lies in no place.
        case value
        /// A place that it lends, and the depth of the block that ends the value in it.
        case place(CheckedPlace, endDepth: Int)
        /// A place that it lends in a temporary, and the depth of the block that made the temporary. It lasts for as
        /// long as the statement that uses it, but not past the block.
        case placeInTemporary(CheckedPlace, madeIn: Int)
    }

    private let module: DeclaredModule
    private let errors: BodyErrors
    private let locals: [CheckedLocal]

    /// How many blocks inside the body's own the code being checked lies in.
    private var depth = 0
    /// The depth of the block that ends the value of each local, or the value a local refers to, indexed by `LocalID`.
    /// What a parameter holds lasts for the whole body, and a local is given its own where it is declared.
    private var endDepths: [Int]
    /// What the expressions being checked give, until the code around each takes its values from the end. An `if` gives
    /// one for each branch, so nested ones share the list instead of joining lists of their own.
    private var given: [Given] = []

    private init(
        module: consuming DeclaredModule,
        errors: consuming BodyErrors,
        locals: consuming [CheckedLocal],
    ) {
        self.module = module
        self.errors = errors
        endDepths = Array(repeating: 0, count: locals.count)
        self.locals = locals
    }

    /// Reports the places that the blocks of `body`, whose every statement checked, lend past their ends.
    static func check(
        _ body: borrowing CheckedBody,
        in module: consuming DeclaredModule,
        reporting errors: consuming BodyErrors,
    ) {
        var checker = EndedPlaceChecker(module: module, errors: errors, locals: body.locals)
        checker.check(body.statements)
    }
}

// MARK: - Statements

private extension EndedPlaceChecker {
    mutating func check(_ statements: borrowing [CheckedStmt]) {
        for statement in copy statements {
            check(statement)
        }
    }

    /// Checks `statements` as a block of their own.
    mutating func checkBlock(_ statements: borrowing [CheckedStmt]) {
        depth += 1
        check(statements)
        depth -= 1
    }

    mutating func check(_ statement: borrowing CheckedStmt) {
        switch copy statement {
        // The value is dropped where it stands. Where the source doesn't say so, it was reported as unused.
        case .expression(let value):
            let start = given.count
            give(value)
            given.removeSubrange(start...)
        case .binding(let local, _, let value):
            declare(local, holding: value)
        case .assign(let place, let value),
            .compoundAssign(let place, _, let value):
            visit(place)
            take(value)
        case .whileStmt(let condition, _, let body):
            take(condition)
            checkBlock(body)
        case .forStmt(let loop):
            check(loop)
        case .scope(let statements),
            .staticIf(let statements, _):
            checkBlock(statements)
        case .returnStmt(let value):
            if let value {
                take(value)
            }
        case .otherTargetExit,
            .breakStmt,
            .continueStmt:
            break
        }
    }

    /// Declares `local`, which a declaration gives `value`. One that refers to a place reports it by its own name
    /// where the place has ended.
    mutating func declare(_ local: borrowing LocalID, holding value: borrowing CheckedExpr?) {
        // A local that owns its value ends it with this block, whether or not the declaration gives it.
        guard locals[local.index].kind.refersToPlace, let value = copy value else {
            endDepths[local.index] = depth
            if let value = copy value {
                take(value)
            }
            return
        }

        // One that refers to a place ends when the place does.
        guard let name = locals[local.index].name else {
            preconditionFailure("a declaration names each reference that it makes")
        }
        let copyability = module.declarations.types.copyability(of: value.type)
        endDepths[local.index] = take(value, heldAt: depth) { checker, place in
            // Where no mark gives the declaration the value, only a longer-lived place can hold it.
            let marks = checker.marks(of: place, holdingValueCopied: copyability)
            return marks.isEmpty
                ? .lentPastBlock(place: marks.place)
                : .referenceOutlivesPlace(binding: name, marks: marks)
        }
    }

    mutating func check(_ loop: borrowing CheckedForLoop) {
        // Work out what the loop goes over before the block that its name and body are in.
        let elementEnd: Int
        switch loop.subject {
        case .range(let range):
            take(range.lower)
            take(range.upper)
            elementEnd = depth + 1
        case .array(let array):
            let arrayEnd = hold(array.value, in: array.local)
            elementEnd = array.elementUse == .move ? depth + 1 : arrayEnd
        }

        // Check what runs for each value.
        depth += 1
        if let name = loop.name {
            endDepths[name.local.index] = elementEnd
        }
        if let condition = loop.condition {
            take(condition)
        }
        check(loop.body)
        depth -= 1
    }

    /// Takes `value` for `subject`, the hidden local that holds it, or refers to it, for the `when` or the `for` that
    /// comes next, and returns the depth of the block that ends it. The statement counts as a block one deeper, since
    /// a value of its own ends with it.
    @discardableResult
    mutating func hold(_ value: borrowing CheckedExpr, in subject: borrowing LocalID) -> Int {
        let end = take(value, heldAt: depth + 1)
        endDepths[subject.index] = end
        return end
    }
}

// MARK: - Expressions

private extension EndedPlaceChecker {
    /// Checks `value`, which the code here takes, and reports each place it lends that ended with its block.
    mutating func take(_ value: borrowing CheckedExpr) {
        _ = take(value, heldAt: depth)
    }

    /// Checks `value`, which the code here takes, and reports each place it lends that ended with its block.
    /// Returns the depth of the block that ends the value, as the general form does.
    mutating func take(_ value: borrowing CheckedExpr, heldAt holder: borrowing Int) -> Int {
        take(value, heldAt: copy holder) { checker, place in
            .lentPastBlock(place: checker.module.diagnosticText(at: place.range))
        }
    }

    /// Checks `value`, which the code here takes, and reports as `error` each place it lends that has ended. Returns
    /// the depth of the block that ends the value, where a block at `holder` holds a value that lies in no place: the
    /// deepest, where branches differ.
    mutating func take(
        _ value: borrowing CheckedExpr,
        heldAt holder: consuming Int,
        reporting error: (borrowing EndedPlaceChecker, CheckedPlace) -> ErrorCode,
    ) -> Int {
        // Find what the value may be.
        let start = given.count
        give(value)

        // Report a place that ended in a block deeper than this one.
        var end: Int?
        for value in given[start...] {
            let valueEnd: Int
            switch value {
            case .value:
                valueEnd = holder
            case .place(let place, let endDepth):
                reportIfEnded(place, in: endDepth, as: error)
                valueEnd = min(endDepth, holder)
            case .placeInTemporary(let place, let blockDepth):
                reportIfEnded(place, in: blockDepth, as: error)
                valueEnd = holder
            }
            end = max(end ?? 0, valueEnd)
        }

        // Take the values off the list.
        given.removeSubrange(start...)
        return end ?? holder
    }

    /// Reports `place` as `error` where the block at `endDepth`, which ends it, is deeper than the code here.
    func reportIfEnded(
        _ place: borrowing CheckedPlace,
        in endDepth: borrowing Int,
        as error: (borrowing EndedPlaceChecker, CheckedPlace) -> ErrorCode,
    ) {
        if endDepth > depth {
            errors.report(error(self, copy place), at: place.range)
        }
    }

    /// Checks `value`, and adds each value that it may give to the list: its own, or those that a block or the
    /// branches of an `if` or a match end in.
    mutating func give(_ value: borrowing CheckedExpr) {
        switch value.kind {
        // These give what their blocks end in.
        case .if(let condition, let then, let otherwise):
            take(condition)
            give(then)
            give(otherwise)
        case .match(let match):
            give(match)
        case .block(let statements, let value):
            give(CheckedBranch(statements: statements, value: value))

        // A place gives itself where it is lent, and otherwise its value.
        case .place(let place, let use):
            switch use {
            case .lend,
                .lendForChange,
                .borrow:
                lend(place)
            case .handOn:
                handOn(place)
            case .copy, .move:
                visit(place)
                given.append(.value)
            }

        // Any other expression gives a value of its own.
        default:
            visitParts(of: value)
            given.append(.value)
        }
    }

    /// Checks `branch` as a block of its own, and gives what it ends in.
    mutating func give(_ branch: borrowing CheckedBranch) {
        depth += 1
        check(branch.statements)
        if let value = branch.value {
            give(value)
        }
        depth -= 1
    }

    mutating func give(_ match: borrowing CheckedMatch) {
        // The subject ends with the match, unless it refers to a place that lasts longer.
        hold(match.value, in: match.subject)

        // Check each arm, whose names its guard and its body see.
        depth += 1
        for arm in match.arms {
            for alternative in arm.test.alternatives {
                checkBlock(alternative.guardNames)
            }
            if let condition = arm.test.condition {
                take(condition)
            }
            depth += 1
            for alternative in arm.test.alternatives {
                check(alternative.entry)
            }
            give(arm.body)
            depth -= 1
        }
        depth -= 1
    }

    /// Checks the parts of `value`, which gives none of them on.
    mutating func visitParts(of value: borrowing CheckedExpr) {
        switch value.kind {
        case .copy(let place),
            .consume(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            visit(place)
        case .unary(_, let operand),
            .filledArray(let operand):
            take(operand)
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            take(left)
            take(right)
        case .call(_, let arguments):
            for argument in arguments {
                visit(argument)
            }
        case .arrayLiteral(let elements):
            for element in elements {
                take(element)
            }
        case .integerLiteral,
            .floatLiteral,
            .boolLiteral:
            break
        case .place,
            .if,
            .match,
            .block:
            preconditionFailure("an expression that may lend a place gives it on")
        }
    }

    mutating func visit(_ argument: borrowing CheckedArgument) {
        switch copy argument {
        case .borrowed(let value),
            .owned(let value):
            take(value)
        case .mutable(let place):
            visit(place)
        }
    }
}

// MARK: - Places

private extension EndedPlaceChecker {
    /// Checks what naming `place` runs, where the code here uses the place itself.
    mutating func visit(_ place: borrowing CheckedPlace) {
        switch place.root {
        case .local:
            break
        case .temporary(let value),
            .pointee(let value, _):
            take(value)
        }
        visitIndices(of: place)
    }

    /// Checks what naming `place` runs, and gives the place.
    mutating func lend(_ place: borrowing CheckedPlace) {
        switch place.root {
        case .local(let local, _):
            given.append(.place(copy place, endDepth: endDepths[local.index]))
        // A part of a value of its own lies in the temporary that holds the value.
        case .temporary(let value) where !value.lendsPlace:
            take(value)
            given.append(.placeInTemporary(copy place, madeIn: depth))
        // A part of a value that a block lends lies where the value does, and ends with it.
        case .temporary(let value):
            let start = given.count
            give(value)
            guard !place.steps.isEmpty else {
                break
            }

            // Branches that give values of their own leave the part in the one temporary that holds the value.
            let branchCount = given.count
            given[start...].removeAll { given in
                if case .value = given {
                    true
                } else {
                    false
                }
            }
            if given.count < branchCount {
                given.append(.placeInTemporary(copy place, madeIn: depth))
            }
        // Nothing the compiler tracks holds a pointer's place, so nothing says when it ends.
        case .pointee(let pointer, _):
            take(pointer)
            given.append(.place(copy place, endDepth: 0))
        }
        visitIndices(of: place)
    }

    /// Checks what naming `place` runs, and gives what each branch that the place starts from gives. A part of a place
    /// that a branch lends ends with the place, and a part of a value that one makes leaves the block as a value.
    mutating func handOn(_ place: borrowing CheckedPlace) {
        guard case .temporary(let value) = place.root else {
            preconditionFailure("a block hands on only a part of what its own branches give")
        }
        give(value)
        visitIndices(of: place)
    }

    /// Checks the index of each element that `place` goes into.
    mutating func visitIndices(of place: borrowing CheckedPlace) {
        for case .element(let index, _, _) in place.steps {
            take(index)
        }
    }

    /// The marks that would give a declaration the value in `place`, which code may copy as `copyability` says, as its
    /// own.
    func marks(
        of place: borrowing CheckedPlace,
        holdingValueCopied copyability: borrowing Copyability,
    ) -> PlaceMarks {
        // The value moves only out of a local that owns it, and never out of a value that keeps it.
        let source: MoveSource? = place.local.map { [place = copy place] local in
            let types = module.declarations.types.table
            return MoveSource(
                holder: .local(locals[local.index].kind),
                enteredTypes: types.enteredTypes(by: place.steps, from: locals[local.index].type),
                among: types,
            )
        }

        // Spell the place as the source does.
        return PlaceMarks(
            module.diagnosticText(at: place.range),
            mayMove: source?.allowsMove ?? false,
            mayCopy: copyability != .moveOnly,
            mayLend: false,
        )
    }
}
