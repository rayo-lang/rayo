import RayoDiagnostics

/// What decides whether code may move the value out of a place: what holds the place, and whether it lies in an
/// array's element.
public struct MoveSource {
    /// What holds a place.
    public enum Holder: Equatable {
        /// A local of the kind.
        case local(LocalKind)
        /// A temporary, which holds a value that no local holds until its statement ends.
        case temporary
        /// The memory at the address a pointer holds, which the compiler doesn't track.
        case pointee
    }

    public let holder: Holder
    /// Whether the place is an array's element, or lies inside one.
    private var liesInElement: Bool

    public init(holder: consuming Holder, liesInElement: consuming Bool) {
        self.holder = holder
        self.liesInElement = liesInElement
    }

    /// Whether code may move the value out of the place, which only code that owns the place may do.
    public var allowsMove: Bool {
        // An element is its array's for as long as the array holds a value, wherever the array lies.
        if liesInElement {
            return false
        }

        // Elsewhere, what holds the place decides.
        return switch holder {
        // A temporary owns what it holds, and so do a `let`, a `var` and a parameter that owns its argument.
        case .temporary,
            .local(.let),
            .local(.var),
            .local(.ownedPart),
            .local(.parameter(.owned)),
            .local(.deinitSelf):
            true
        // Borrowing a place for change still leaves the value with its owner.
        case .local(.refLet),
            .local(.refVar),
            .local(.parameter(.borrowed)),
            .local(.parameter(.mutable)):
            false
        // The compiler can't tell whether the memory at an address holds a value, so nothing would say that a move
        // left none there.
        case .pointee:
            false
        }
    }

    /// What a statement writes before the place to drop the value it holds, which code may copy as `copyability` says,
    /// or nil where no such statement can: an element of a temporary drops only with the rest of its array, and a value
    /// that code can neither copy nor move out of its place stays there.
    public func dropMark(ofValueCopied copyability: borrowing Copyability) -> DropMark? {
        // `_ =` takes an implicitly copyable value bare, since it copies it.
        guard copyability != .implicit else {
            return .bare
        }

        // `_ =` also moves any value it may out of a temporary, which dies with its statement.
        guard holder != .temporary else {
            return allowsMove ? .bare : nil
        }

        // Any other value is moved where code may move it out of the place, and copied where it can't.
        guard !allowsMove else {
            return .consume
        }
        return copyability == .moveOnly ? nil : .copy
    }
}
