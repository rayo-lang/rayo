import RayoCheckedModule

/// What checking an expression gives before its position is known: a typed value, or one that waits for its position
/// to settle its type.
enum CheckedValue {
    case typed(CheckedExpr)
    case waiting(WaitingValue)

    /// The value's type, where it has one or a part of it fixes one; nil where its position settles it.
    var type: RayoType? {
        switch self {
        case .typed(let value):
            value.type
        case .waiting(let value):
            value.type
        }
    }

    /// The value's type, or the type it settles to where its position gives none. Nil for a value that can't settle
    /// then, such as `[]`, or an implicit member, which names a member of no type until its position gives one.
    var typeOrDefault: RayoType? {
        switch self {
        case .typed(let value):
            value.type
        case .waiting(let value):
            value.defaultType
        }
    }

    /// The fewest levels of nested arrays and pointers that any type the value settles to has.
    var typeLevels: Int {
        switch self {
        case .typed(let value):
            value.type.typeLevels
        case .waiting(let value):
            value.typeLevels
        }
    }

    /// Whether the value fits `type`, as a call asks when it picks among overloads, where `declarations` gives the
    /// members an implicit member names. A number literal's value counts, so it fits only a type that takes it.
    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        switch self {
        case .typed(let value):
            TypeFit.fits(value.type, type)
        case .waiting(let value):
            value.fits(type, in: declarations)
        }
    }

    /// Whether the value fits `type` as an operand of arithmetic, where a number literal's value doesn't count.
    func fitsApartFromLiterals(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        switch self {
        case .typed(let value):
            TypeFit.fits(value.type, copy type)
        case .waiting(let value):
            value.fitsApartFromLiterals(type, in: declarations)
        }
    }

    /// Whether the value names a member whose declaration failed, where it stands for a value of `type`.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        switch self {
        case .typed:
            false
        case .waiting(let value):
            value.namesFailedMember(in: type, among: declarations)
        }
    }

    /// Whether a position that expects `type` takes the value, though a literal in it may be one `type` can't hold.
    func canSettle(to type: RayoType, in declarations: Declarations) -> Bool {
        switch self {
        case .typed(let value):
            TypeFit.fits(value.type, type)
        case .waiting(let value):
            value.canSettle(to: type, in: declarations)
        }
    }

    /// Whether the value has type Void, whatever position it stands in.
    var isVoid: Bool {
        switch self {
        case .typed(let value):
            value.type == .void
        case .waiting(let value):
            value.isVoid
        }
    }

    /// Whether the value is a missing result, or ends in one in a branch or an element.
    var endsInMissingResult: Bool {
        switch self {
        case .typed:
            false
        case .waiting(let value):
            value.endsInMissingResult
        }
    }

    /// Whether the source writes the value as a `&` of a place.
    var lendsPlace: Bool {
        switch self {
        case .typed:
            false
        case .waiting(let value):
            value.lendsPlace
        }
    }

    /// Whether the value, or any branch of it that runs to its end, is written as a `&` of a place.
    var mayLendPlace: Bool {
        switch self {
        case .typed:
            false
        case .waiting(let value):
            value.mayLendPlace
        }
    }

    /// Whether the source writes the value as a `mutable` of a place.
    var lendsForChange: Bool {
        switch self {
        case .typed:
            false
        case .waiting(let value):
            value.lendsForChange
        }
    }

    /// The one type that `operands`, those of one operator, settle to together where nothing else gives them one, or
    /// nil where there is none that each can settle to.
    static func sharedDefault(
        of operands: borrowing [CheckedValue],
        in declarations: borrowing Declarations,
    ) -> RayoType? {
        guard let agreed = agreedType(of: operands.map { ($0.type, $0.typeOrDefault) }),
              operands.allSatisfy({ $0.canSettle(to: agreed, in: declarations) }) else {
            return nil
        }
        return agreed
    }

    /// The one type that values standing side by side, such as an array literal's elements or an `if`'s branches,
    /// settle to where their position gives none, from each value's own type and its type or default. The first type
    /// a value fixes wins, so an untyped value takes the typed values' type. Where none fixes one, the first default
    /// among them does, or `Double` in place of `Int` where another defaults to it. Nil where no value gives a type.
    static func agreedType(of values: [(type: RayoType?, typeOrDefault: RayoType?)]) -> RayoType? {
        // A fixed type rules.
        if let fixed = values.lazy.compactMap(\.type).first {
            return fixed
        }

        // An integer literal is a float too, and a float literal is no integer, so a Double default takes both.
        let defaults = values.compactMap(\.typeOrDefault)
        guard let first = defaults.first else {
            return nil
        }
        return defaults.dropFirst().reduce(first) { mergedDefault(of: $0, $1) }
    }

    /// The type that two values settle to together, where they default to `left` and to `right`: `left`, but with a
    /// Double in place of each Int where `right` has one. Arrays of two counts, which no type settles, still share
    /// their elements' type, so their count is the only error.
    private static func mergedDefault(of left: RayoType, _ right: RayoType) -> RayoType {
        switch (left, right) {
        case (.scalar(.int), .scalar(.double)):
            right
        case (.array(let count, let element), .array(_, let other)):
            .array(count: count, element: mergedDefault(of: element, other))
        default:
            left
        }
    }
}
