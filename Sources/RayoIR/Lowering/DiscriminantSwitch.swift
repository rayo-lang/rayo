import RayoCheckedModule

/// Consecutive arms that can share one read of a match subject's discriminant.
/// A guard or nested pattern ends the run so its tests execute only on the original path.
struct DiscriminantSwitch: ~Copyable {
    struct Arm {
        let tags: [Int128]
        let body: CheckedBranch
    }

    let selector: CheckedExpr
    let arms: [Arm]
    let fallback: CheckedBranch

    init?(
        _ condition: consuming CheckedExpr,
        then first: consuming CheckedBranch,
        otherwise rest: consuming CheckedBranch,
    ) {
        // The first test identifies the subject shared by the switch arms.
        guard let initial = Alternatives(consume condition) else {
            return nil
        }
        var arms = [Arm(tags: initial.tags, body: consume first)]
        var seen = Set(initial.tags)
        var tail = consume rest

        // Keep the first matching arm. LLVM requires each switch value to appear only once.
        while let next = Self.nextTest(in: tail), case .if(let test, let body, let remaining) = next.kind,
              let group = Alternatives(test), group.subject == initial.subject {
            let tags = group.tags.filter { seen.insert($0).inserted }
            guard !tags.isEmpty else {
                break
            }
            arms.append(Arm(tags: tags, body: body))
            tail = remaining
        }

        // A single tag only needs a comparison.
        guard seen.count > 1 else {
            return nil
        }
        selector = initial.selector
        self.arms = consume arms
        fallback = consume tail
    }

    /// When all remaining arms exit, their test is a statement. Otherwise it supplies the branch value.
    private static func nextTest(in branch: borrowing CheckedBranch) -> CheckedExpr? {
        if branch.statements.isEmpty {
            return branch.value
        }

        guard branch.value == nil, branch.statements.count == 1,
              case .expression(let test) = branch.statements[0] else {
            return nil
        }
        return test
    }

    /// A single case or a group such as `.idle, .done`. Only a held subject can safely be read just once.
    private struct Alternatives: ~Copyable {
        let subject: LocalID
        let selector: CheckedExpr
        let tags: [Int128]

        init?(_ expression: consuming CheckedExpr) {
            // Walk the chain of alternatives back to its leftmost test.
            var current = consume expression
            var alternatives: [CheckedExpr] = []
            while case .shortCircuit(.or, let left, let right) = current.kind {
                alternatives.append(right)
                current = left
            }

            // Collect each tag once in source order, checking that every test reads the same local.
            guard let first = Self.test(current) else {
                return nil
            }
            var tags = [first.tag]
            var seen = Set(tags)
            for alternative in alternatives.reversed() {
                guard let item = Self.test(alternative), item.subject == first.subject else {
                    return nil
                }
                if seen.insert(item.tag).inserted {
                    tags.append(item.tag)
                }
            }

            // The switch evaluates the shared selector once for all these tags.
            subject = first.subject
            selector = first.selector
            self.tags = consume tags
        }

        private static func test(_ expression: borrowing CheckedExpr) -> (
            subject: LocalID, selector: CheckedExpr, tag: Int128
        )? {
            guard case .binary(.comparison(.equal), let selector, let expected) = expression.kind,
                  case .discriminant(let place) = selector.kind, place.steps.isEmpty, let subject = place.local,
                  case .caseTag(let variant, _) = expected.kind else {
                return nil
            }
            return (subject, selector, Int128(variant.index))
        }
    }
}
