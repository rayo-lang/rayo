internal import RayoIR
internal import RayoSource

/// Finding places, and reading and writing the values at them.
extension SymbolicMachine {
    /// `place`, as a run that reaches `state` finds it, where the source names it at `range`.
    func resolve(_ place: Place, in state: PathState, at range: SourceRange) throws(UnsupportedCode) -> ResolvedPlace {
        guard case .local(let local) = place.root else {
            throw UnsupportedCode("reaches memory through a pointer", at: range)
        }
        let steps = place.steps.map { step -> ResolvedStep in
            switch step {
            case .field(let position), .element(let position): .part(position)
            case .elementAt(let index): .element(Self.held(by: index.index, in: state).term)
            }
        }
        return ResolvedPlace(local: local, steps: steps)
    }

    /// The value at `place` where a run reaches `state`.
    mutating func read(_ place: ResolvedPlace, in state: PathState) -> SymbolicValue {
        var value = Self.held(by: place.local.index, in: state)
        for step in place.steps {
            switch step {
            case .part(let position):
                value = value.parts[position]
            // An array of no elements has none to index, and the index's check fails on every path that reaches here.
            case .element(let index) where !value.parts.isEmpty:
                value = script.element(of: value.parts, at: index)
            case .element:
                break
            }
        }
        return value
    }

    /// Stores `value` at `place`, where the source names it at `range`.
    mutating func store(
        _ value: SymbolicValue, at place: Place, in state: inout PathState, at range: SourceRange,
    ) throws(UnsupportedCode) {
        try store(value, at: resolve(place, in: state, at: range), in: &state)
    }

    /// Stores `value` at `place`, a place a run found where it reached `state`.
    mutating func store(_ value: SymbolicValue, at place: ResolvedPlace, in state: inout PathState) {
        let local = place.local.index
        guard !place.steps.isEmpty else {
            state.locals[local] = value
            return
        }
        state.locals[local] = replacing(Self.held(by: local, in: state), at: place.steps[...], with: value)
    }

    /// `whole` with the part that `steps` lead to replaced by `value`. An element at an index a term gives is replaced
    /// in each element, where the index is that element's.
    private mutating func replacing(
        _ whole: SymbolicValue, at steps: ArraySlice<ResolvedStep>, with value: SymbolicValue,
    ) -> SymbolicValue {
        guard let step = steps.first else { return value }
        var parts = whole.parts
        switch step {
        case .part(let position):
            parts[position] = replacing(parts[position], at: steps.dropFirst(), with: value)
        case .element(let index):
            for position in parts.indices {
                let replaced = replacing(parts[position], at: steps.dropFirst(), with: value)
                let isHere = script.equal(index, .bits(Int128(position), width: index.sort.width))
                parts[position] = script.choose(isHere, replaced, parts[position])
            }
        }
        return .parts(parts)
    }

    /// The value the local at `index` holds where a run reaches `state`, which the ownership checks make sure it holds
    /// wherever the IR reads it.
    private static func held(by index: Int, in state: PathState) -> SymbolicValue {
        guard let value = state.locals[index] else { preconditionFailure("the IR reads local %\(index) with no value") }
        return value
    }
}
