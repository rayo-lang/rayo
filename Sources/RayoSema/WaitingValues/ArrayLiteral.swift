import RayoCheckedModule
import RayoDiagnostics
import RayoSource

/// An array literal's elements, each checked on its own, and where the source writes the literal.
struct ArrayLiteral {
    let elements: [CheckedValue]
    let range: SourceLocation
    /// The fewest levels of nested arrays and pointers that any type the literal settles to has: one more than its
    /// deepest element has, whether or not an element gives the literal a type.
    let typeLevels: Int
    /// Whether any element ends in a missing result.
    let endsInMissingResult: Bool

    init(elements: [CheckedValue], range: SourceLocation) {
        self.elements = elements
        self.range = range
        // The elements worked out their own answers when they were made, so making each literal of a nest costs the
        // same at any depth.
        typeLevels = 1 + (elements.map(\.typeLevels).max() ?? 0)
        endsInMissingResult = elements.contains(where: \.endsInMissingResult)
    }

    /// The type the elements settle to where the literal's position gives none: the one type they agree on.
    var defaultElementType: RayoType? {
        CheckedValue.agreedType(of: elements.map { ($0.type, $0.typeOrDefault) })
    }

    /// The array of as many elements as the literal of `element`, or nil where `element` is.
    private func array(of element: RayoType?) -> RayoType? {
        element.map { .array(count: UInt64(elements.count), element: $0) }
    }
}

extension ArrayLiteral: TypeWaitingForm {
    /// The array of the type an element fixes, where one does.
    var type: RayoType? {
        array(of: elements.lazy.compactMap(\.type).first)
    }

    /// The array of the type the elements agree on.
    var defaultType: RayoType? {
        array(of: defaultElementType)
    }

    /// Whether `type` is an array of as many elements as the literal, each of which fits its element type.
    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        guard case .array(let count, let element) = type, count == elements.count else {
            return false
        }
        return elements.allSatisfy { $0.fits(element, in: declarations) }
    }

    /// Whether an element names a member that failed, of the element type of `type`.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        guard case .array(_, let element) = copy type else {
            return false
        }
        return elements.contains { $0.namesFailedMember(in: element, among: declarations) }
    }

    /// Whether `type` is an array of as many elements as the literal, each of which can settle to its element type.
    func canSettle(to type: RayoType, in declarations: Declarations) -> Bool {
        guard case .array(let count, let element) = type, count == elements.count else {
            return false
        }
        return elements.allSatisfy { $0.canSettle(to: element, in: declarations) }
    }

    func settled(toward type: RayoType?, by expressions: ExpressionChecker) -> CheckedExpr? {
        ArrayLiteralChecker(expressions: expressions).settled(self, toward: type)
    }

    /// Reports the elements' errors, and not the literal's own, whose type the failed expression would have given.
    func reportErrors(by expressions: ExpressionChecker) {
        expressions.reportSettlingErrors(of: elements)
    }
}

/// Settles an array literal to a type: the array type its position expects, or, where it expects none, an array of
/// the one type its elements give.
private struct ArrayLiteralChecker {
    let expressions: ExpressionChecker

    private var errors: BodyErrors { expressions.errors }

    /// Settles `literal` to `type` where it is an array type, and otherwise to the array of its elements' one type.
    func settled(_ literal: ArrayLiteral, toward type: RayoType?) -> CheckedExpr? {
        switch type {
        // An array type gives the literal its count, and its elements their type.
        case .array(let count, let element)?:
            settled(literal, toArrayOf: count, element, mismatch: nil)

        // Any other position leaves the literal the type its elements give.
        default:
            settledByElements(literal)
        }
    }

    /// Settles `literal` to an array of as many elements as it has, of the type its elements give: that of its first
    /// typed element, or, where none is typed, the first default type among them. Reports an empty literal, which no
    /// element gives a type, and each element of another type.
    private func settledByElements(_ literal: ArrayLiteral) -> CheckedExpr? {
        // An empty literal has no element to give it a type.
        guard !literal.elements.isEmpty else {
            errors.report(.emptyArrayLiteral, at: literal.range)
            return nil
        }
        // Nor has one whose elements are each an empty literal, or hold only empty literals; each is reported, unless
        // a missing result beside them may have given them a type.
        guard let element = literal.defaultElementType else {
            guard !expressions.reportMissingResults(among: literal.elements) else {
                return nil
            }
            for element in literal.elements {
                _ = expressions.settled(element, toward: nil, at: .arrayElement)
            }
            return nil
        }
        let mismatch = Expectation.Mismatch.always(ErrorCode.elementTypesDiffer)
        return settled(literal, toArrayOf: UInt64(literal.elements.count), element, mismatch: mismatch)
    }

    /// Settles `literal` to an array of `count` values of `element`. Reports a literal of another count, and each
    /// element that doesn't have the type `element`, with the error `mismatch` gives, or the checker's own where it
    /// is nil.
    private func settled(
        _ literal: ArrayLiteral,
        toArrayOf count: UInt64,
        _ element: RayoType,
        mismatch: Expectation.Mismatch?,
    ) -> CheckedExpr? {
        let type = RayoType.array(count: count, element: element)

        // A literal of another count would leave elements without a value, or values with no element to hold them.
        let hasCount = literal.elements.count == count
        if !hasCount {
            let typeName = expressions.typeName(of: type)
            let needs = ElementCount(count)
            errors.report(
                .arrayLiteralCount(type: typeName, needs: needs, found: literal.elements.count),
                at: literal.range,
            )
        }

        // Every element is settled, so each one's errors are reported, before any failure fails the literal.
        let expected = Expectation(element, at: .arrayElement, mismatch: mismatch)
        let settled = literal.elements.map { expressions.settled($0, expecting: expected) }
        let elements = settled.compactMap { $0 }
        guard hasCount, elements.count == settled.count else {
            return nil
        }
        return CheckedExpr(kind: .arrayLiteral(elements), type: type, range: literal.range)
    }
}
