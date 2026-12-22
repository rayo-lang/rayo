internal import Synchronization

/// A program's structs, and how a value of each of its types lies in memory. A struct whose declaration failed keeps
/// its ID, with no type under it, and no body of the program reaches it.
///
/// A type's layout is worked out the first time it's asked for, and kept for every later ask, so the stages from
/// checking on lay out only the types they use.
public struct TypeTable: Equatable, Sendable {
    /// The structs, indexed by `StructID`, nil for a struct whose declaration failed.
    private let entries: [StructType?]
    /// The layout of each struct laid out so far, which every copy of the table shares.
    private let layouts = StructLayouts()

    /// The table of `structs`, each of which checked, so none contains itself, indexed by `StructID`.
    public init(structs: consuming [StructType]) {
        entries = structs
    }

    /// The table of `entries`, indexed by `StructID`, nil for each struct whose declaration failed.
    public init(entries: consuming [StructType?]) {
        self.entries = entries
    }

    /// The structs whose declarations checked, in the order of their IDs.
    public var structs: [StructType] {
        entries.compactMap(\.self)
    }

    /// The table of a program that declares no struct.
    public static let empty = TypeTable(structs: [])

    /// The struct `id`, which must have checked.
    public subscript(id: StructID) -> StructType {
        // A body that reaches a failed declaration is tainted, and no stage after checking sees it.
        guard let structure = entries[id.index] else {
            preconditionFailure("'\(id.name)' failed to declare, so no checked program reaches it")
        }
        return structure
    }

    /// The fields of `type`, which must be a struct, in the order it declares them.
    public func fields(of type: borrowing RayoType) -> [Field] {
        guard case .named(.structure(let id)) = copy type else {
            preconditionFailure("only a struct holds fields")
        }
        return self[id].fields
    }

    /// How a value of `type`, which isn't Void, lies in memory. Checking reports a type whose size doesn't fit in an
    /// Int, so the type must have a layout.
    public func layout(of type: borrowing RayoType) -> Layout {
        guard let layout = layoutIfFits(type) else {
            preconditionFailure("\(copy type) is too large to lay out")
        }
        return layout
    }

    /// How the fields of `type`, which must be a struct whose size fits in an Int, lie in its memory.
    public func structLayout(of type: borrowing RayoType) -> StructLayout {
        guard let layout = structLayoutIfFits(type) else {
            preconditionFailure("\(copy type) is too large to lay out")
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

    /// Whether a value of `type` holds a pointer, whole or in a part, through which code given the value may change
    /// a place. No struct holds itself by value, so the recursion ends.
    func holdsPointer(_ type: borrowing RayoType) -> Bool {
        switch type {
        case .pointer:
            true
        case .scalar,
            .void:
            false
        case .array(_, let element):
            holdsPointer(element)
        // A struct whose declaration failed holds nothing that a checked body reaches.
        case .named(.structure(let id)):
            entries[id.index]?.fields.contains { holdsPointer($0.type) } ?? false
        }
    }

    /// The structs laid out so far.
    var laidOut: Set<RayoType> {
        layouts.cache.withLock { Set($0.keys) }
    }

    /// Whether `left` and `right` declare the same structs, which decide every layout.
    public static func == (left: borrowing TypeTable, right: borrowing TypeTable) -> Bool {
        left.entries == right.entries
    }

    /// The layout of `type`, or nil where its size doesn't fit in an Int.
    private func layoutIfFits(_ type: borrowing RayoType) -> Layout? {
        switch type {
        case .scalar(let scalar):
            scalar.layout
        case .named(.structure):
            structLayoutIfFits(type)?.layout
        case .array(let count, let element):
            layoutIfFits(element)?.array(of: count)
        // A pointer is one address, whatever it points to.
        case .pointer:
            Self.pointerLayout
        case .void:
            preconditionFailure("no value of type Void lies in memory")
        }
    }

    /// The layout of the struct `type`, or nil where its size doesn't fit in an Int. No struct holds itself by value,
    /// so the recursion through its fields ends.
    private func structLayoutIfFits(_ type: borrowing RayoType) -> StructLayout? {
        // A struct laid out already keeps its layout.
        let type = copy type
        if let known = layouts.cache.withLock({ $0[type] }) {
            return known
        }

        // Lay out the fields first, since a field's layout is its type's; one too large makes the struct too large.
        var fields: [Layout] = []
        for field in self.fields(of: type) {
            guard let layout = layoutIfFits(field.type) else {
                return nil
            }
            fields.append(layout)
        }

        // Lay the fields out in the struct, those of an enum's cases over each other.
        guard case .named(.structure(let id)) = type else {
            return nil
        }
        let computed = if let cases = self[id].cases {
            StructLayout(fields: fields, cases: cases)
        } else {
            StructLayout(fields: fields)
        }
        guard let layout = computed else {
            return nil
        }

        // Two threads that lay out one struct at once work out the same layout, so either may keep it.
        layouts.cache.withLock { $0[type] = layout }
        return layout
    }
}

/// The struct layouts a `TypeTable` has worked out, shared by the threads that ask it.
private final class StructLayouts: Sendable {
    let cache = Mutex<[RayoType: StructLayout]>([:])
}
