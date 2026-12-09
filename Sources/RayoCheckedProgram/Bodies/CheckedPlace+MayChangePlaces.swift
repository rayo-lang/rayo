extension CheckedPlace {
    /// Whether naming the place may change a place: its root's value, the pointer it lies at, or an index in it may.
    var mayChangePlaces: Bool {
        switch root {
        case .temporary(let value), .pointee(let value, _): if value.mayChangePlaces { return true }
        case .local: break
        }
        return steps.contains { step in
            if case .element(let index, _, _) = step { index.mayChangePlaces } else { false }
        }
    }
}
