/// The state of a dataflow analysis at a point of a function: what the analysis knows there, such as what each local
/// holds. The state says which way a walk through the function's control-flow graph carries it, and what each effect
/// of a statement or terminator does to it, and `DataflowSolver` carries it through the blocks. It is public, since
/// the solver's public inlinable code names it.
public protocol DataflowState: Equatable {
    /// What the state needs to know of the function it is carried through to take it across an effect, such as the
    /// types of the function's places; `Void` where it needs nothing.
    associatedtype Function

    var direction: DataflowDirection { get }

    /// The state where a path on which `self` holds meets one on which `other` does. A merge only grows a state: what
    /// it returns holds all that each of the two holds, so merging either of them into it again changes nothing. A
    /// state can grow only so far, which is what brings the solver to a stop.
    func merged(with other: borrowing Self) -> Self

    /// Takes the state across `effect`, an effect in `function`, in its direction: from just before the effect to just
    /// after it going forward, and from just after it to just before it going backward.
    mutating func apply(_ effect: borrowing Effect, in function: borrowing Function)
}

extension DataflowState {
    /// Takes the state across `effects`, the effects of one statement or terminator in `function`, or of a run of them,
    /// in its direction: in their order going forward, and in reverse going backward.
    @inlinable public mutating func apply(_ effects: consuming ArraySlice<Effect>, in function: borrowing Function) {
        switch direction {
        case .forward:
            for effect in effects {
                apply(effect, in: function)
            }
        // A slice reversed is a view of it, so the walk back copies none of the effects.
        case .backward:
            for effect in effects.reversed() {
                apply(effect, in: function)
            }
        }
    }
}
