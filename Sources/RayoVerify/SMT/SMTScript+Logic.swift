/// The Boolean terms, which fold the constants a path's condition is mostly built of, so a path that no branch has
/// narrowed stays `true`, and a check that can't fail on any path is seen to be `false` before a solver is asked.
extension SMTScript {
    mutating func and(_ terms: Term...) -> Term {
        and(terms)
    }

    mutating func and(_ terms: [Term]) -> Term {
        // A false conjunct makes the whole false, and a true one adds nothing.
        if terms.contains(.false) { return .false }
        let kept = Array(Set(terms.filter { $0 != .true })).sorted { $0.text < $1.text }
        if kept.isEmpty { return .true }
        if kept.count == 1 { return kept[0] }
        return apply("and", kept, giving: .bool)
    }

    mutating func or(_ terms: [Term]) -> Term {
        // A true disjunct makes the whole true, and a false one adds nothing.
        if terms.contains(.true) { return .true }
        let kept = Array(Set(terms.filter { $0 != .false })).sorted { $0.text < $1.text }
        if kept.isEmpty { return .false }
        if kept.count == 1 { return kept[0] }
        return apply("or", kept, giving: .bool)
    }

    mutating func not(_ term: Term) -> Term {
        switch term {
        case .true: .false
        case .false: .true
        default: apply("not", [term], giving: .bool)
        }
    }

    /// `then` where `condition` holds, and `otherwise` where it doesn't.
    mutating func ite(_ condition: Term, then: Term, otherwise: Term) -> Term {
        if condition == .true || then == otherwise { return then }
        if condition == .false { return otherwise }
        return apply("ite", [condition, then, otherwise], giving: then.sort)
    }

    mutating func equal(_ left: Term, _ right: Term) -> Term {
        if left == right { return .true }
        // Two different truth values are never equal; two different integers fold as `=` does.
        if Set([left, right]) == [.true, .false] { return .false }
        return apply("=", [left, right], giving: .bool)
    }
}
