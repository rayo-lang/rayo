/// A value as the verifier follows it: a scalar's term, or the parts of a struct or an array, in order, each a value
/// of its own. Void is a value of no parts.
indirect enum SymbolicValue: Hashable, Sendable {
    case scalar(Term)
    case parts([SymbolicValue])

    /// The scalar's term. Only a value of a scalar type is asked for one.
    var term: Term {
        guard case .scalar(let term) = self else { preconditionFailure("the IR uses an aggregate as a scalar") }
        return term
    }

    /// The parts of a struct or an array. Only such a value is asked for them.
    var parts: [SymbolicValue] {
        guard case .parts(let parts) = self else { preconditionFailure("the IR steps into a scalar") }
        return parts
    }
}

extension SMTScript {
    /// `then` where `condition` holds, and `otherwise` where it doesn't, part by part.
    mutating func choose(_ condition: Term, _ then: SymbolicValue, _ otherwise: SymbolicValue) -> SymbolicValue {
        switch (then, otherwise) {
        case (.scalar(let then), .scalar(let otherwise)):
            .scalar(ite(condition, then: then, otherwise: otherwise))
        case (.parts(let then), .parts(let otherwise)):
            .parts(zip(then, otherwise).map { choose(condition, $0, $1) })
        default:
            preconditionFailure("two paths hold values of different shapes in one place")
        }
    }

    /// The element of `elements` at `index`, a UInt that an `index` operation checked is below their count.
    mutating func element(of elements: [SymbolicValue], at index: Term) -> SymbolicValue {
        // Past the last element the index can't be, so the last stands where no other index matches.
        var chosen = elements[elements.count - 1]
        for (position, element) in elements.enumerated().dropLast().reversed() {
            chosen = choose(equal(index, .bits(Int128(position), width: index.sort.width)), element, chosen)
        }
        return chosen
    }
}
