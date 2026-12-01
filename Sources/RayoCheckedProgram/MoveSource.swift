/// What decides whether code may move the value out of a place: what holds the place, and whether it lies in an
/// array's element.
package struct MoveSource {
    /// What holds a place.
    package enum Holder: Equatable {
        /// A local of the kind.
        case local(LocalKind)
        /// A temporary, which holds a value that no local holds until its statement ends.
        case temporary
        /// The memory at the address a pointer holds, which the compiler doesn't track.
        case pointee
    }

    package var holder: Holder
    /// Whether the place is an array's element, or lies inside one.
    package var liesInElement: Bool

    package init(holder: Holder, liesInElement: Bool) {
        self.holder = holder
        self.liesInElement = liesInElement
    }

    /// Whether code may move the value out of the place, which only code that owns the place may do.
    package var allowsMove: Bool {
        // An element is its array's for as long as the array holds a value, wherever the array lies.
        if liesInElement { return false }

        return switch holder {
        // A temporary owns what it holds, and so do a `let`, a `var` and a parameter that owns its argument.
        case .temporary, .local(.let), .local(.var), .local(.parameter(.owned)): true
        // A `ref let` and a borrowing parameter hold a value that another place owns.
        case .local(.refLet), .local(.parameter(.borrowed)), .local(.parameter(.mutable)): false
        // The compiler can't tell whether the memory at an address holds a value, so nothing would say that a move
        // left none there.
        case .pointee: false
        }
    }
}
