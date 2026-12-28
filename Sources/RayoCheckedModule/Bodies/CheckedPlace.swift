import RayoSource

/// A place the source names: a local, or a value that no local holds, and the steps the source takes into it, such as
/// `e.stats.hp` or `e.party[i].hp`.
public struct CheckedPlace: Sendable {
    public var root: CheckedPlaceRoot
    /// The steps from the root to the place, outermost first; none where the place is the root itself.
    public var steps: [CheckedPlaceStep]

    public init(root: consuming CheckedPlaceRoot, steps: consuming [CheckedPlaceStep] = []) {
        self.root = root
        self.steps = steps
    }

    /// The local that holds the place, or nil where a temporary holds it or it lies at the address a pointer holds.
    public var local: LocalID? {
        if case .local(let local, _) = root {
            local
        } else {
            nil
        }
    }

    /// Whether a temporary holds the place, which dies with its statement.
    public var liesInTemporary: Bool {
        if case .temporary = root {
            true
        } else {
            false
        }
    }

    /// Whether the place lies in a temporary that owns its value, such as a call's result, so nothing else holds the
    /// place. A temporary stands for the place of something else where a branch or an `unsafe` block lends it that.
    public var liesInOwnedTemporary: Bool {
        if case .temporary(let value) = root {
            !value.lendsPlace
        } else {
            false
        }
    }

    /// Whether the place lies in a temporary on some path at least, though a branch may lend another place on others.
    public var mayLieInTemporary: Bool {
        if case .temporary(let value) = root {
            value.mayLieInTemporary
        } else {
            false
        }
    }

    /// Where the source names the whole place.
    public var range: SourceLocation {
        switch steps.last {
        case .field(_, _, _, let range)?,
            .element(_, _, let range)?,
            .payload(_, _, let range)?:
            range
        case nil:
            root.range
        }
    }

    /// The part of a temporary that this place is the whole of, where an `unsafe` around the part gives it, as the one
    /// in `(unsafe makePair().a).hp` does; nil for any other place.
    public var partOfTemporary: CheckedPlace? {
        guard steps.isEmpty,
              case .temporary(let value) = root,
              case .place(let part, .lend) = value.kind,
              part.liesInTemporary
        else {
            return nil
        }
        return part
    }

    /// The place that `step` leads to from this one. An `unsafe` around a part of a temporary leaves the part where it
    /// lies, so a step from there goes on in the same temporary.
    public func appending(_ step: consuming CheckedPlaceStep) -> CheckedPlace {
        if let part = partOfTemporary {
            return part.appending(step)
        }
        return CheckedPlace(root: root, steps: steps + [step])
    }
}

/// What a place starts from.
public enum CheckedPlaceRoot: Sendable {
    /// A local, which the source names at `range`.
    case local(LocalID, range: SourceLocation)
    /// A value that no local holds, such as a call's result, which lowering holds in a temporary.
    case temporary(CheckedExpr)
    /// The place at the address the value of a pointer holds, which the source names as the pointer's `pointee` at
    /// `range`. Nothing the compiler tracks holds the place, so code may change it whatever holds the pointer.
    case pointee(of: CheckedExpr, range: SourceLocation)

    /// Where the source names the root.
    public var range: SourceLocation {
        switch self {
        case .local(_, let range),
            .pointee(_, let range):
            range
        case .temporary(let value):
            value.range
        }
    }
}
