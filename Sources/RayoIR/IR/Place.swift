import RayoCheckedModule
import RayoSource

/// A local, or the place at the address a local holds, or a part of either that steps from it lead to. Two places are
/// equal where they take the same steps from the same root, wherever the source names each.
public struct Place: Hashable, Sendable {
    /// The root in one word: the index of its local where it is a local, and the complement of the pointer's index,
    /// which is negative, where it is the place at a pointer's address. Places fill the IR and the states its analyses
    /// copy, so a place keeps to the two words a local and its steps take, where an enum of the root would add a third.
    private let packedRoot: Int
    /// The steps from the root to the place, outermost first; none where the place is the root itself.
    public let steps: [PlaceStep]

    public init(root: borrowing PlaceRoot, steps: consuming [PlaceStep] = []) {
        packedRoot = switch root {
        case .local(let local):
            local.index
        case .pointee(let pointer):
            ~pointer.index
        }
        self.steps = steps
    }

    public var root: PlaceRoot {
        packedRoot >= 0 ? .local(LocalID(index: packedRoot)) : .pointee(of: LocalID(index: ~packedRoot))
    }

    /// The local the place lies in, or nil where it lies at the address a pointer holds, which the compiler doesn't
    /// track.
    public var local: LocalID? {
        packedRoot >= 0 ? LocalID(index: packedRoot) : nil
    }

    /// The place that `step` leads to from this one.
    public func appending(_ step: consuming PlaceStep) -> Place {
        Place(root: root, steps: steps + [step])
    }

    /// The place that the first `count` steps lead to, which holds this one.
    public func prefix(_ count: borrowing Int) -> Place {
        Place(root: root, steps: Array(steps.prefix(count)))
    }

    /// The locals that hold the indices of the elements the place steps into, in the order of its steps. Finding the
    /// place reads each of them.
    public var indexLocals: [LocalID] {
        steps.compactMap { step in
            guard case .elementAt(let local) = step else {
                return nil
            }
            return local
        }
    }

    /// Lends `visit` each read that finding the place makes, where the source names it at `range`: one of the local
    /// that holds the pointer it lies at, where it lies at one, then one of each local that holds an index it finds an
    /// element by, in the order of its steps.
    ///
    /// Every analysis walks the effects of each place it meets, and most places make no such read, so the walk is
    /// inlined where it is lent `visit`, and reads the steps in place, with no array of `indexLocals` made for each.
    @inline(always)
    func forEachFindingRead(at range: consuming SourceLocation, _ visit: borrowing (Effect) -> Void) {
        if case .pointee(let pointer) = root {
            visit(.read(Place(root: .local(pointer)), at: range))
        }
        for case .elementAt(let local) in steps {
            visit(.read(Place(root: .local(local)), at: range))
        }
    }

    /// The type of the value at the place in `body`, a body of a program whose structs `types` holds, and which holds
    /// the place's root.
    public func type(in body: borrowing IRBody, types: borrowing TypeTable) -> RayoType {
        var type = root.type(in: body)
        for step in steps {
            type = step.type(from: type, types: types)
        }
        return type
    }

    /// Whether `other` is certainly this place or a part inside it: it starts from the same root and takes the same
    /// steps first. A store asks this to find which values it replaces. So `a[%8]` certainly contains neither `a[%9]`
    /// nor `a[0]`, though it may overlap both.
    public func mustContain(_ other: borrowing Place) -> Bool {
        packedRoot == other.packedRoot && other.steps.starts(with: steps)
    }

    /// Whether this place and `other` may overlap: whether one may lie inside the other when the code runs. A rule
    /// that must hold of every place that might share memory, such as which accesses conflict, asks this. Two fields
    /// of one value lie apart, and so do two elements of one array at different indices the IR writes, and the places
    /// inside each. An element at an index a local holds may be any element of its array. A pointer may point
    /// anywhere, so a place at a pointer's address may overlap any place but those beside it at the same address.
    public func mayOverlap(_ other: borrowing Place) -> Bool {
        guard packedRoot == other.packedRoot else {
            return local == nil || other.local == nil
        }
        for (left, right) in zip(steps, other.steps) {
            // Different cases reuse the same bytes. Their nested field numbers describe unrelated layouts.
            if case .payload(let a, _) = left, case .payload(let b, _) = right, a != b {
                return true
            }
            if !left.mayLeadToSamePart(as: right) {
                return false
            }
        }
        return true
    }
}

/// What a place starts from.
public enum PlaceRoot: Hashable, Sendable {
    /// A local.
    case local(LocalID)
    /// The memory at the address that the local, a pointer, holds, which the compiler doesn't track.
    case pointee(of: LocalID)

    /// The type of the value at the root in `body`.
    func type(in body: borrowing IRBody) -> RayoType {
        switch self {
        case .local(let local):
            body.locals[local.index].type
        // Lowering finds a place at an address only through a local that holds a pointer.
        case .pointee(let pointer):
            if case .pointer(let pointee) = body.locals[pointer.index].type {
                pointee
            } else {
                preconditionFailure("the IR finds a place at the address a non-pointer holds")
            }
        }
    }
}
