import RayoDiagnostics
internal import Synchronization

/// The structs and enums of a program's modules, and how a value of each of its types lies in memory. A struct or an
/// enum whose declaration failed keeps its ID, with no type under it, and no body of the program reaches it.
///
/// A type's layout is worked out the first time it's asked for, and kept for every later ask, so the stages from
/// checking on lay out only the types they use.
public struct TypeTable: Equatable, Sendable {
    /// The structs and enums, indexed by `StructID`, nil for one whose declaration failed.
    private let entries: [NamedType?]
    /// Whether some struct or enum declares a `deinit`. Where none does, no value of the program has anything to
    /// destroy, and no stage does any work to find out what.
    public let declareDeinits: Bool
    /// What was worked out for each entry so far, which every copy of the table shares.
    private let known = KnownTypes()

    /// The table of `structs` alone, each of which checked, so none contains itself, indexed by `StructID`.
    public init(structs: consuming [StructType]) {
        self.init(entries: structs.map(NamedType.structure))
    }

    /// The table of `entries`, indexed by `StructID`, nil for each struct or enum whose declaration failed.
    public init(entries: consuming [NamedType?]) {
        declareDeinits = entries.contains { $0?.declaresDeinit ?? false }
        self.entries = entries
    }

    /// The table of these types with `entries` after them, which the next IDs index, nil for each struct or enum whose
    /// declaration failed. The types of `entries` may hold these, so the new table lays out both.
    public func adding(_ entries: borrowing [NamedType?]) -> TypeTable {
        TypeTable(entries: self.entries + entries)
    }

    /// The index of the next struct or enum added to the table, which counts those whose declarations failed.
    public var nextIndex: Int {
        entries.count
    }

    /// The structs and enums whose declarations checked, in the order of their IDs.
    public var declared: [NamedType] {
        entries.compactMap(\.self)
    }

    /// The struct or enum `id`, which must have checked.
    public subscript(id: StructID) -> NamedType {
        // A body that reaches a failed declaration is tainted, and no stage after checking sees it.
        guard let type = entries[id.index] else {
            preconditionFailure("'\(id.name)' failed to declare, so no checked program reaches it")
        }
        return type
    }

    /// How a value of `type`, which isn't Void, lies in memory. Checking reports a type whose size doesn't fit in an
    /// Int, so the type must have a layout.
    public func layout(of type: borrowing RayoType) -> Layout {
        guard let layout = layoutIfFits(type) else {
            preconditionFailure("\(copy type) is too large to lay out")
        }
        return layout
    }

    /// How the fields of the struct `id`, whose size fits in an Int, lie in its memory.
    public func structLayout(of id: borrowing StructID) -> StructLayout {
        // An enum has no fields, and its parts are laid out apart.
        guard case .structure(let layout)? = namedLayoutIfFits(id) else {
            preconditionFailure("'\(id.name)' is no struct that fits in memory")
        }
        return layout
    }

    /// How the tag and the payloads of the enum `id`, whose size fits in an Int, lie in its memory.
    public func enumLayout(of id: borrowing StructID) -> EnumLayout {
        // A struct has neither.
        guard case .enumeration(let layout)? = namedLayoutIfFits(id) else {
            preconditionFailure("'\(id.name)' is no enum that fits in memory")
        }
        return layout
    }

    /// Whether the size of a value of `type`, which isn't Void, fits in an Int, so that the value can lie in memory.
    public func fitsInMemory(_ type: borrowing RayoType) -> Bool {
        layoutIfFits(type) != nil
    }

    /// The most bytes one value on the stack may take: `Int.max` on a target with 32-bit pointers, so that a
    /// program whose values fit on one target's stack fits on every target's.
    static let largestStackValue = Int(Int32.max)

    /// How a pointer lies in memory: one 64-bit address. The emitter refuses a target whose pointers differ.
    public static let pointerLayout = Layout(size: 8, alignment: 8)

    /// Whether a value of `type`, which fits in memory, may lie on the stack: it is Void, or its size is at most
    /// `largestStackValue`.
    public func fitsOnStack(_ type: borrowing RayoType) -> Bool {
        copy type == .void || layout(of: type).size <= Self.largestStackValue
    }

    /// How code may copy a value of `type`. Scalars, pointers and copyable enums without payloads are copied with
    /// nothing written. A type that lists `~Copyable`, declares a `deinit`, or holds a move-only value is move-only.
    public func copyability(of type: borrowing RayoType) -> Copyability {
        switch type {
        case .scalar, .pointer:
            .implicit
        case .void:
            .written
        case .array(_, let element):
            copyability(of: element) == .moveOnly ? .moveOnly : .written
        case .named(.structure(let id)):
            copyability(of: id)
        }
    }

    /// How code may copy a value of the struct or enum `id`. The first ask works it out.
    private func copyability(of id: borrowing StructID) -> Copyability {
        // A type asked for already keeps its answer.
        let id = copy id
        if let copyability = known.copyabilities.withLock({ $0[id] }) {
            return copyability
        }

        // Neither kind holds itself by value, so the recursion through what it holds ends. A type whose declaration
        // failed was reported, and keeps nothing that holds it from being copied.
        let copyability: Copyability = switch entries[id.index] {
        case let type? where type.moveOnlyReason != nil || type.heldTypes.contains { isMoveOnly($0) }:
            .moveOnly
        case .enumeration(let enumeration) where !enumeration.hasPayload:
            .implicit
        case .structure,
            .enumeration,
            nil:
            .written
        }

        // Two threads that ask for one type at once work out the same answer, so either may keep it.
        known.copyabilities.withLock { $0[id] = copyability }
        return copyability
    }

    /// Whether no value of `type` is ever copied.
    private func isMoveOnly(_ type: borrowing RayoType) -> Bool {
        copyability(of: type) == .moveOnly
    }

    /// The first part of a value of `type` that is move-only by its own type's declaration, or nil where `type` is
    /// copyable.
    public func moveOnlyPart(of type: borrowing RayoType) -> MoveOnlyPart? {
        guard isMoveOnly(type) else {
            return nil
        }

        // Go into the first move-only value held at each level, down to a type that is move-only by itself.
        var path = PartPath()
        var part = copy type
        while true {
            switch part {
            case .array(_, let element):
                path.append(.element)
                part = element
            case .named(.structure(let id)):
                if let reason = self[id].moveOnlyReason {
                    return MoveOnlyPart(path: path, type: id, reason: reason)
                }
                part = enterMoveOnlyPart(of: self[id], along: &path)
            case .scalar, .pointer, .void:
                preconditionFailure("\(part) is copyable, so no move-only value holds it alone")
            }
        }
    }

    /// The type of the first move-only value that `type` holds, which must hold one, with the steps to it added to
    /// `path`.
    private func enterMoveOnlyPart(of type: borrowing NamedType, along path: inout PartPath) -> RayoType {
        switch type {
        // A struct names each of its fields.
        case .structure(let structure):
            for field in structure.fields where isMoveOnly(field.type) {
                path.append(.named(field.name))
                return field.type
            }
        // An enum names each of its cases, and labels some of the values that they hold.
        case .enumeration(let enumeration):
            for item in enumeration.cases {
                for value in item.payload where isMoveOnly(value.type) {
                    path.append(.payload(ofCase: item.name))
                    if let label = value.label {
                        path.append(.named(label))
                    }
                    return value.type
                }
            }
        }
        preconditionFailure("'\(type.name)' is move-only, and not by itself, so it holds a move-only value")
    }

    /// Whether `type` itself declares a `deinit`, whatever a value of it holds.
    public func declaresDeinit(_ type: borrowing RayoType) -> Bool {
        if case .named(.structure(let id)) = copy type {
            self[id].declaresDeinit
        } else {
            false
        }
    }

    /// Whether destroying a value of `type` runs a `deinit`: its own type's, or that of a type it holds by value at any
    /// depth. A pointer owns nothing, so destroying one runs none.
    public func needsDestroying(_ type: borrowing RayoType) -> Bool {
        guard declareDeinits else {
            return false
        }
        return switch type {
        case .scalar,
            .pointer,
            .void:
            false
        // An array of no elements holds nothing to destroy.
        case .array(let count, let element):
            count > 0 && needsDestroying(element)
        case .named(.structure(let id)):
            needsDestroying(id)
        }
    }

    /// Whether destroying a value of the struct or enum `id` runs a `deinit`. The first ask works it out.
    private func needsDestroying(_ id: borrowing StructID) -> Bool {
        // A type asked for already keeps its answer.
        let id = copy id
        if let needsDestroying = known.destroying.withLock({ $0[id] }) {
            return needsDestroying
        }

        // A type whose declaration failed holds nothing that a checked body reaches.
        let needsDestroying = if let type = entries[id.index] {
            type.declaresDeinit || type.heldTypes.contains { self.needsDestroying($0) }
        } else {
            false
        }

        // Two threads that ask for one type at once work out the same answer, so either may keep it.
        known.destroying.withLock { $0[id] = needsDestroying }
        return needsDestroying
    }

    /// The struct or enum that destroying a value of `type` destroys, the element of an array included, or nil where
    /// that runs no `deinit`.
    func destroyedType(in type: borrowing RayoType) -> StructID? {
        guard needsDestroying(type) else {
            return nil
        }
        return switch type {
        case .array(_, let element):
            destroyedType(in: element)
        case .named(.structure(let id)):
            id
        case .scalar,
            .pointer,
            .void:
            nil
        }
    }

    /// The structs and enums whose values are destroyed with a value of the one at `index`, which holds them itself.
    /// One whose declaration failed holds none.
    func typesDestroyed(withValueOf index: borrowing Int) -> [StructID] {
        guard declareDeinits, let type = entries[copy index] else {
            return []
        }
        return type.heldTypes.compactMap { destroyedType(in: $0) }
    }

    /// Whether a value of `type` holds a pointer, whole or in a part, through which code given the value may change
    /// a place. No struct or enum holds itself by value, so the recursion ends.
    func holdsPointer(_ type: borrowing RayoType) -> Bool {
        switch type {
        case .pointer:
            true
        case .scalar, .void:
            false
        case .array(_, let element):
            holdsPointer(element)
        case .named(.structure(let id)):
            holdsPointer(id)
        }
    }

    /// Whether a value of the struct or enum `id` holds a pointer. The first ask works it out.
    private func holdsPointer(_ id: borrowing StructID) -> Bool {
        // A type asked for already keeps its answer.
        let id = copy id
        if let holdsPointer = known.pointerHolding.withLock({ $0[id] }) {
            return holdsPointer
        }

        // A type whose declaration failed holds nothing that a checked body reaches.
        let holdsPointer = entries[id.index]?.heldTypes.contains { self.holdsPointer($0) } ?? false

        // Two threads that ask for one type at once work out the same answer, so either may keep it.
        known.pointerHolding.withLock { $0[id] = holdsPointer }
        return holdsPointer
    }

    /// The structs and enums laid out so far.
    var laidOut: Set<StructID> {
        known.layouts.withLock { Set($0.keys) }
    }

    /// Whether `left` and `right` declare the same structs and enums, which decide every layout.
    public static func == (left: borrowing TypeTable, right: borrowing TypeTable) -> Bool {
        left.entries == right.entries
    }

    /// The layout of `type`, or nil where its size doesn't fit in an Int.
    private func layoutIfFits(_ type: borrowing RayoType) -> Layout? {
        switch type {
        case .scalar(let scalar):
            scalar.layout
        case .named(.structure(let id)):
            namedLayoutIfFits(id)?.layout
        case .array(let count, let element):
            layoutIfFits(element)?.array(of: count)
        // A pointer is one address, whatever it points to.
        case .pointer:
            Self.pointerLayout
        case .void:
            preconditionFailure("no value of type Void lies in memory")
        }
    }

    /// The layout of the struct or enum `id`, or nil where its size doesn't fit in an Int. Neither holds itself by
    /// value, so the recursion through the values it holds ends.
    private func namedLayoutIfFits(_ id: borrowing StructID) -> NamedLayout? {
        // A type laid out already keeps its layout.
        let id = copy id
        if let layout = known.layouts.withLock({ $0[id] }) {
            return layout
        }

        // Lay out what it holds, as its kind arranges it.
        let computed: NamedLayout? = switch self[id] {
        case .structure(let type):
            layouts(of: type.fields.map(\.type)).flatMap(StructLayout.init(fields:)).map(NamedLayout.structure)
        case .enumeration(let type):
            enumLayoutIfFits(type).map(NamedLayout.enumeration)
        }
        guard let layout = computed else {
            return nil
        }

        // Two threads that lay out one type at once work out the same layout, so either may keep it.
        known.layouts.withLock { $0[id] = layout }
        return layout
    }

    /// The layout of `type`, or nil where its size doesn't fit in an Int.
    private func enumLayoutIfFits(_ type: borrowing EnumType) -> EnumLayout? {
        // Lay out the values of each case; one too large makes the enum too large.
        var payloads: [[Layout]] = []
        for item in type.cases {
            guard let payload = layouts(of: item.payload.map(\.type)) else {
                return nil
            }
            payloads.append(payload)
        }

        // Arrange them after the tag.
        return EnumLayout(tag: type.tag.layout, payloads: payloads)
    }

    /// The layout of each of `types`, none of which is Void, or nil where one's size doesn't fit in an Int.
    private func layouts(of types: borrowing [RayoType]) -> [Layout]? {
        var layouts: [Layout] = []
        for type in copy types {
            guard let layout = layoutIfFits(type) else {
                return nil
            }
            layouts.append(layout)
        }
        return layouts
    }
}

/// What a `TypeTable` has worked out about its structs and enums, shared by the threads that ask it.
private final class KnownTypes: Sendable {
    let layouts = Mutex<[StructID: NamedLayout]>([:])
    /// Whether each holds a pointer.
    let pointerHolding = Mutex<[StructID: Bool]>([:])
    /// How code may copy a value of each.
    let copyabilities = Mutex<[StructID: Copyability]>([:])
    /// Whether destroying a value of each runs a `deinit`.
    let destroying = Mutex<[StructID: Bool]>([:])
}
