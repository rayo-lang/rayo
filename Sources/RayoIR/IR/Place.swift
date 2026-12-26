import RayoCheckedModule
import RayoSource

/// A local, the place a reference names, or the place at a pointer's address, or a part of one that steps from it
/// lead to. Two places are equal where they take the same steps from the same root, wherever the source names each.
public struct Place: Hashable, Sendable {
    /// The root in one word: the index of its local where it is a local, and otherwise the complement, which is
    /// negative, of twice the index of the local that holds the address, plus one where that is a reference. Places
    /// fill the IR and the states its analyses copy, so a place keeps to the two words a local and its steps take,
    /// where an enum of the root would add a third.
    private let packedRoot: Int
    /// The steps from the root to the place, outermost first; none where the place is the root itself.
    public let steps: [PlaceStep]

    public init(root: borrowing PlaceRoot, steps: consuming [PlaceStep] = []) {
        packedRoot = switch root {
        case .local(let local):
            local.index
        case .pointee(let pointer):
            ~(pointer.index << 1)
        case .referent(let reference):
            ~(reference.index << 1 | 1)
        }
        self.steps = steps
    }

    public var root: PlaceRoot {
        guard packedRoot < 0 else {
            return .local(LocalID(index: packedRoot))
        }
        let holder = LocalID(index: ~packedRoot >> 1)
        return ~packedRoot & 1 == 0 ? .pointee(of: holder) : .referent(of: holder)
    }

    /// The local whose own storage the place lies in, or nil where it lies at an address that a local holds.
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
    /// that holds the address it lies at, where it lies at one, then one of each local that holds an index it finds an
    /// element by, in the order of its steps.
    ///
    /// Every analysis walks the effects of each place it meets, and most places make no such read, so the walk is
    /// inlined where it is lent `visit`, and reads the steps in place, with no array of `indexLocals` made for each.
    @inline(always)
    func forEachFindingRead(at range: consuming SourceLocation, _ visit: borrowing (Effect) -> Void) {
        switch root {
        case .local:
            break
        case .pointee(let holder),
            .referent(let holder):
            visit(.read(Place(root: .local(holder)), at: range))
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
    /// inside each. An element at an index a local holds may be any element of its array. An address may lead
    /// anywhere, so a place at one may overlap any place but those beside it at the same address.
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
    /// The place that the local, a reference, names, which stays borrowed for as long as the reference is used.
    case referent(of: LocalID)

    /// The local itself, or the one that holds the address the place lies at.
    public var holder: LocalID {
        switch self {
        case .local(let holder),
            .pointee(let holder),
            .referent(let holder):
            holder
        }
    }

    /// The type of the value at the root in `body`.
    func type(in body: borrowing IRBody) -> RayoType {
        switch self {
        case .local(let local):
            body.locals[local.index].type
        // Lowering finds a place at an address only through a local that holds one.
        case .pointee(let holder),
            .referent(let holder):
            if case .pointer(let pointee) = body.locals[holder.index].type {
                pointee
            } else {
                preconditionFailure("the IR finds a place at the address a non-pointer holds")
            }
        }
    }
}
