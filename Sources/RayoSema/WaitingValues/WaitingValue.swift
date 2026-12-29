import RayoCheckedModule

/// A value checked on its own that waits for the position it stands in. The set of forms is closed: a `switch` over one
/// names each, with no `default`, so a new form doesn't compile until every caller says what it does with it.
indirect enum WaitingValue {
    /// A number literal, whose type the position settles.
    case numberLiteral(NumberLiteral)
    /// An operator on operands that wait for a type themselves, which settle to the position's.
    case operation(WaitingOperation)
    /// An array literal, whose position may give its elements their type.
    case arrayLiteral(ArrayLiteral)
    /// An implicit member, whose position gives the type it is a member of.
    case implicitMember(ImplicitMember)
    /// A call that returns nothing, though its function may have been meant to, which only some positions take.
    case missingResult(MissingResult)
    /// A type passed as an argument, which waits for the function that the call reaches.
    case typeValue(TypeValue)

    /// A place written bare, which the position decides what to do with.
    case barePlace(BarePlace)
    /// A `&` of a place, which only some positions take.
    case lentPlace(LentPlace)
    /// A `mutable` of a place, which only some positions take.
    case mutablyLentPlace(MutablyLentPlace)

    /// An `unsafe` block, or `unsafe` before an expression, which hands its position to the value it ends in.
    case block(BlockValue)
    /// An `if` or a `when`, which hands its position to the value of the branch that runs.
    case branched(BranchedValue)
}

// MARK: - What each form answers for itself

extension WaitingValue {
    /// The form's own answers.
    private var form: any WaitingForm {
        switch self {
        case .numberLiteral(let literal):
            literal
        case .operation(let operation):
            operation
        case .arrayLiteral(let literal):
            literal
        case .implicitMember(let member):
            member
        case .missingResult(let missing):
            missing
        case .typeValue(let type):
            type
        case .barePlace(let bare):
            bare
        case .lentPlace(let lent):
            lent
        case .mutablyLentPlace(let lent):
            lent
        case .block(let block):
            block
        case .branched(let branched):
            branched
        }
    }

    /// The type a part of the value fixes, whatever position it stands in; nil where only its position can give it one.
    var type: RayoType? {
        form.type
    }

    /// The type the value settles to where its position gives none, or nil where it can't settle to any then.
    var defaultType: RayoType? {
        form.defaultType
    }

    /// Whether the value fits `type`, as a call asks when it picks among overloads.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        form.fits(copy type, in: copy declarations)
    }

    /// Settles the value toward `type` where it stands in `position`: to `type` where it can, and otherwise as it
    /// would where its position gives no type. Returns nil after reporting what keeps it from settling.
    func settled(
        toward type: borrowing RayoType?,
        at position: borrowing Position,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        form.settled(toward: copy type, at: copy position, by: copy expressions)
    }

    /// Settles the value to the type `expected` names, or returns nil after reporting each part that can't take it.
    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        form.settled(expecting: copy expected, by: copy expressions)
    }

    /// Reports the errors the value's parts give on their own, where the expression that holds it never settles it.
    func reportErrors(by expressions: borrowing ExpressionChecker) {
        form.reportErrors(by: copy expressions)
    }
}

// MARK: - What several forms answer alike

extension WaitingValue {
    /// The fewest levels of nested arrays and pointers that any type the value settles to has.
    var typeLevels: Int {
        switch self {
        // No number is nested, nor is Void, a member says nothing of its type, and a type settles to no value.
        case .numberLiteral,
            .operation,
            .implicitMember,
            .missingResult,
            .typeValue:
            0
        case .arrayLiteral(let literal):
            literal.typeLevels

        // A place has the type of the value it holds.
        case .barePlace(let bare):
            bare.placeType.typeLevels
        case .lentPlace(let lent):
            lent.placeType.typeLevels
        case .mutablyLentPlace(let lent):
            lent.placeType.typeLevels

        // The values that a block and an `if` end in have the levels.
        case .block(let block):
            block.value.typeLevels
        case .branched(let branched):
            branched.typeLevels
        }
    }

    /// Whether settling the value to `type` gives a value of that type. A literal in it that `type` can't hold is
    /// reported as it settles, so the value can settle to a type it doesn't fit.
    func canSettle(to type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        switch self {
        // A literal's value doesn't count.
        case .numberLiteral(let literal):
            literal.canSettle(to: type)
        case .operation(let operation):
            operation.canSettle(to: type)
        case .arrayLiteral(let literal):
            literal.canSettle(to: copy type, in: copy declarations)

        // The values that a block and an `if` end in may be literals.
        case .block(let block):
            block.value.canSettle(to: copy type, in: copy declarations)
        case .branched(let branched):
            branched.canSettle(to: type, in: declarations)

        // Any other settles to just the types it fits.
        case .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            fits(type, in: declarations)
        }
    }

    /// Whether the value fits `type` as an operand of arithmetic, where the value of a number literal in it doesn't
    /// count, since no arithmetic is worked out.
    func fitsApartFromLiterals(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        switch self {
        case .numberLiteral(let literal):
            literal.canSettle(to: type)

        // The values that a block and an `if` end in may be literals.
        case .block(let block):
            block.value.fitsApartFromLiterals(type, in: declarations)
        case .branched(let branched):
            branched.fitsApartFromLiterals(type, in: declarations)

        // An operator already leaves its literals' values out, and any other form is no number literal.
        case .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            fits(type, in: declarations)
        }
    }

    /// Whether the value names a member whose declaration failed, where it stands for a value of `type`, so nothing
    /// says whether it fits. The value fits then, so its use reports nothing more.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        switch self {
        case .implicitMember(let member):
            member.namesFailedMember(in: type, among: declarations)

        // Look in the values that the others hold.
        case .operation(let operation):
            operation.namesFailedMember(in: type, among: declarations)
        case .arrayLiteral(let literal):
            literal.namesFailedMember(in: type, among: declarations)
        case .block(let block):
            block.value.namesFailedMember(in: type, among: declarations)
        case .branched(let branched):
            branched.namesFailedMember(in: type, among: declarations)

        // A number, a call, a type and a place name no member without its type.
        case .numberLiteral,
            .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether the value has type Void, whatever position it stands in. No answer looks into an array, so asking it of
    /// each literal of a nest costs the same at any depth.
    var isVoid: Bool {
        switch self {
        // A block has the type of the value it ends in, and an `if` or a `when` worked out its own when it was made.
        case .block(let block):
            block.value.isVoid
        case .branched(let branched):
            branched.type == .void

        // A missing result has an error of its own, and no other form gives Void.
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether the value is a missing result, or ends in one in a branch or an element.
    var endsInMissingResult: Bool {
        switch self {
        case .missingResult:
            true
        case .arrayLiteral(let literal):
            literal.endsInMissingResult
        case .block(let block):
            block.value.endsInMissingResult
        case .branched(let branched):
            branched.endsInMissingResult

        // An operator refuses an operand that ends in one, and a member's arguments don't give it a type.
        case .numberLiteral,
            .operation,
            .implicitMember,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether the source writes the value as a `&` of a place.
    var lendsPlace: Bool {
        switch self {
        case .lentPlace:
            true
        case .block(let block):
            block.value.lendsPlace
        case .branched(let branched):
            branched.lendsPlace
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether the value, or any branch of it that runs to its end, is written as a `&` of a place.
    var mayLendPlace: Bool {
        switch self {
        case .lentPlace:
            true
        case .block(let block):
            block.value.mayLendPlace
        case .branched(let branched):
            branched.mayLendPlace
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether the source writes the value as a `mutable` of a place.
    var lendsForChange: Bool {
        switch self {
        case .mutablyLentPlace:
            true
        case .block(let block):
            block.value.lendsForChange
        case .branched(let branched):
            branched.lendsForChange
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace:
            false
        }
    }
}
