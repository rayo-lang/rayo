import RayoDiagnostics

/// What decides whether code may move the value out of a place: what holds the place, and what the place lies in on the
/// way to it from there.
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

    /// How a place lies in what holds it.
    public enum Position: Equatable {
        /// The place is all that the holder holds.
        case whole
        /// The place is a part of it.
        case part
        /// The place is an array's element, or lies inside one.
        case element
        /// The place is a part of a value of the type, whose `deinit` takes the value whole.
        case partOfDestroyed(StructID)
    }

    public let holder: Holder
    public let position: Position

    /// The source of a move out of the place that `holder` holds inside values of `enteredTypes`, outermost first,
    /// whose structs and enums `types` holds. The first is what the holder holds, and there is none where the place is
    /// that value whole.
    public init(holder: consuming Holder, enteredTypes: borrowing [RayoType], among types: borrowing TypeTable) {
        // The `deinit` that is running keeps nothing whole for its own sake.
        let isInOwnDeinit = holder == .local(.deinitSelf)
        position = Self.position(inside: enteredTypes, isInOwnDeinit: isInOwnDeinit, among: types)
        self.holder = holder
    }

    /// The position of a place inside values of `entered`, outermost first, the first of which its own `deinit` is
    /// destroying where `isInOwnDeinit`.
    private static func position(
        inside entered: borrowing [RayoType],
        isInOwnDeinit: borrowing Bool,
        among types: borrowing TypeTable,
    ) -> Position {
        // An element stays with its array, whatever holds the array.
        if entered.contains(where: \.isArray) {
            return .element
        }

        // Otherwise, the outermost value with a `deinit` that isn't running yet keeps its parts.
        let named = (copy entered).dropFirst(copy isInOwnDeinit ? 1 : 0).compactMap(\.structID)
        if let keeping = named.first(where: { [types = copy types] in types[$0].declaresDeinit }) {
            return .partOfDestroyed(keeping)
        }

        // Nothing on the way to any other place keeps it.
        return entered.isEmpty ? .whole : .part
    }

    /// Whether code may move the value out of the place, which only code that owns the place may do.
    public var allowsMove: Bool {
        switch position {
        // The array, or the `deinit`, needs each part for as long as the value lives, wherever it lies.
        case .element,
            .partOfDestroyed:
            false
        // The value that a `deinit` is destroying gives up its parts alone.
        case .whole where holder == .local(.deinitSelf):
            false
        // Any other place is for its holder to give up.
        case .whole,
            .part:
            holderOwnsValue
        }
    }

    /// Whether what holds the place owns its value.
    private var holderOwnsValue: Bool {
        switch holder {
        // A temporary owns what it holds, and so do a `let`, a `var`, a parameter that owns its argument,
        // and the `self` of an initializer.
        case .temporary,
            .local(.let),
            .local(.var),
            .local(.ownedPart),
            .local(.parameter(.owned)),
            .local(.deinitSelf),
            .local(.initSelf):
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

private extension RayoType {
    var isArray: Bool {
        if case .array = self {
            true
        } else {
            false
        }
    }

    /// The struct or the enum that the type is, or nil for any other type.
    var structID: StructID? {
        if case .named(.structure(let id)) = self {
            id
        } else {
            nil
        }
    }
}

extension TypeTable {
    /// The type of each value that `steps` go into, from a value of `type` on: that value's own, then that of the part
    /// each step but the last leads to.
    public func enteredTypes(by steps: borrowing [CheckedPlaceStep], from type: consuming RayoType) -> [RayoType] {
        var holder = type
        var entered: [RayoType] = []
        for step in copy steps {
            entered.append(holder)
            holder = self.type(of: step, from: holder)
        }
        return entered
    }

    /// The type of the part that `step` leads to from a value of `holder`.
    private func type(of step: borrowing CheckedPlaceStep, from holder: borrowing RayoType) -> RayoType {
        switch (copy step, copy holder) {
        case (.field(_, let field, _, _), _):
            return field.type
        case (.element, .array(_, let element)):
            return element
        case (.payload(let variant, let index, _), .named(.structure(let id))):
            guard case .enumeration(let enumeration) = self[id] else {
                preconditionFailure("only an enum has a payload")
            }
            return enumeration.cases[variant.index].payload[index].type
        case (.element, _),
            (.payload, _):
            preconditionFailure("the source steps into a part of \(copy holder), which has none")
        }
    }
}
