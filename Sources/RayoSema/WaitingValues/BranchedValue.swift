import RayoCheckedModule
import RayoSource

/// An `if` used for its value, checked on its own: its condition, each branch's statements and how the branch ends,
/// and the type its branches agree on. The values the branches end in wait for the `if`'s position, which the branch
/// that runs stands in.
struct BranchedValue {
    let condition: CheckedExpr
    let then: Branch
    let otherwise: Branch
    /// Where the source writes the whole `if`.
    let range: SourceLocation
    /// The type the one rule for values side by side picks for the branches, whether or not each can take it.
    let ruledType: RayoType?
    /// The type the branches agree on that each of them can take, or nil where they agree on none that all take.
    let agreedType: RayoType?
    /// Whether a branch fixes a type, whatever position the `if` stands in.
    private let fixesType: Bool
    /// The fewest levels of nested array types that any type the `if` settles to has: as many as its deepest branch.
    let arrayLevels: Int

    /// The `if` of `condition`, `then` and `otherwise` that the source gives at `range`, whose branches agree on a
    /// type only where each can take it, as `declarations` gives the members an implicit member names.
    init(
        condition: consuming CheckedExpr,
        then: consuming Branch,
        otherwise: consuming Branch,
        range: consuming SourceLocation,
        in declarations: borrowing Declarations,
    ) {
        // Work out the types and array levels once, from the branches' own, which an `if` in a branch worked out when
        // it was made, so making each `if` of a nest costs the same at any depth.
        let ends = [then.end, otherwise.end]
        let ruledType = CheckedValue.agreedType(of: ends.map { ($0.type, $0.typeOrDefault) })
        let areAgreed = if let ruledType {
            ends.allSatisfy { $0.canSettle(to: ruledType, in: declarations) }
        } else {
            false
        }

        // Keep them beside the parts.
        self.condition = condition
        self.then = then
        self.otherwise = otherwise
        self.range = range
        self.ruledType = ruledType
        agreedType = areAgreed ? ruledType : nil
        fixesType = ends.contains { $0.type != nil }
        arrayLevels = ends.map(\.arrayLevels).max() ?? 0
    }

    var branches: [Branch] {
        [then, otherwise]
    }

    /// How each branch ends.
    var ends: [End] {
        branches.map(\.end)
    }

    /// How each branch that runs to its end does so.
    var reachedEnds: [End] {
        ends.filter(\.isReached)
    }
}

extension BranchedValue {
    /// A branch: the statements it runs, and how it ends.
    struct Branch {
        var statements: [CheckedStmt]
        var end: End
    }

    /// How a branch ends.
    enum End {
        /// In an expression, whose value the branch gives.
        case value(CheckedValue)
        /// In another statement, or in none, at the given place, so the branch gives Void.
        case void(at: SourceLocation)
        /// Nowhere: no run reaches the branch's end, so it gives no value, and fits any type.
        case leaves

        /// The value the branch ends in, where it ends in one.
        var value: CheckedValue? {
            if case .value(let value) = self {
                value
            } else {
                nil
            }
        }

        /// Whether a run reaches the end.
        var isReached: Bool {
            if case .leaves = self {
                false
            } else {
                true
            }
        }

        /// The type the end fixes: its value's, or Void.
        var type: RayoType? {
            switch self {
            case .value(let value):
                value.type
            case .void:
                .void
            case .leaves:
                nil
            }
        }

        /// The type the end fixes, or its value's default type.
        var typeOrDefault: RayoType? {
            if case .value(let value) = self {
                value.typeOrDefault
            } else {
                type
            }
        }

        /// The fewest levels of nested array types that the end's value has: none where it gives Void or no value.
        var arrayLevels: Int {
            value?.arrayLevels ?? 0
        }

        /// Whether the end fits `type`, as a call asks when it picks among overloads. One that no run reaches fits
        /// any type.
        func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
            switch self {
            case .value(let value):
                value.fits(copy type, in: copy declarations)
            case .void:
                TypeFit.fits(.void, copy type)
            case .leaves:
                true
            }
        }

        /// Whether the end can stand where a position expects `type`, though a literal in it may be one `type`
        /// can't hold. One that no run reaches can stand anywhere.
        func canSettle(to type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
            switch self {
            case .value(let value):
                value.canSettle(to: copy type, in: copy declarations)
            case .void:
                TypeFit.fits(.void, copy type)
            case .leaves:
                true
            }
        }
    }
}

extension BranchedValue: WaitingValue {
    /// The type the branches agree on, where one of them fixes it, so a branch that waits takes the typed branches'
    /// type. None where a branch can't take it, since the `if` then fails wherever it stands.
    var type: RayoType? {
        fixesType ? agreedType : nil
    }

    var defaultType: RayoType? {
        agreedType
    }

    /// Whether every branch that runs to its end gives a value that fits `type`. An `if` that every branch leaves
    /// gives no value, so it fits no type here, and its position reports it where it expects none.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        let reached = reachedEnds
        return !reached.isEmpty && reached.allSatisfy { $0.fits(type, in: declarations) }
    }

    /// Reports the branches' errors, and that they don't agree on a type. Where no branch gives a type, as where each
    /// ends in an implicit member, the failed expression would have given it, so its lack isn't reported.
    func reportErrors(by expressions: borrowing ExpressionChecker) {
        guard ruledType == nil, ends.contains(where: \.isReached) else {
            _ = settled(toward: nil, at: .operand, by: expressions)
            return
        }
        expressions.reportSettlingErrors(of: ends.map(\.value))
    }

    /// Whether the value a branch gives names a member that failed.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        ends.contains { $0.value?.namesFailedMember(in: type, among: declarations) ?? false }
    }

    /// Whether every branch that runs to its end gives a value that can settle to `type`, by the same rule.
    func canSettle(to type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        // An `if` that every branch leaves gives no value to settle.
        let reached = reachedEnds
        guard !reached.isEmpty else {
            return false
        }

        // The agreed type already answers for the ruled type. Asking the branches again would visit every nested `if`.
        if copy type == ruledType {
            return agreedType != nil
        }
        return reached.allSatisfy { $0.canSettle(to: type, in: declarations) }
    }

    /// Whether every branch that runs to its end ends in a `&` of a place.
    var lendsPlace: Bool {
        let reached = reachedEnds
        return !reached.isEmpty && reached.allSatisfy { $0.value?.lendsPlace ?? false }
    }

    /// Whether any branch that runs to its end ends in a `&` of a place.
    var mayLendPlace: Bool {
        reachedEnds.contains { $0.value?.mayLendPlace ?? false }
    }

    /// Whether every branch that runs to its end ends in a `mutable` of a place.
    var lendsForChange: Bool {
        let reached = reachedEnds
        return !reached.isEmpty && reached.allSatisfy { $0.value?.lendsForChange ?? false }
    }

    /// Settles the branches toward `type`, with each branch's value standing in `position`, since the `if` hands its
    /// position to the branch that runs.
    func settled(
        toward type: consuming RayoType?,
        at position: borrowing Position,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        BranchChecker(expressions: copy expressions).settled(self, toward: type, at: position)
    }

    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        BranchChecker(expressions: copy expressions).settled(self, expecting: expected)
    }
}
