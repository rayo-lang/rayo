/// An array of a fixed count whose copies share the parts none of them changed, so copying, merging and comparing
/// copies cost only what differs between them.
///
/// Its code is public and inlinable, so each module compiles it for its own elements: Swift specializes another
/// module's generic code only where it is both, and otherwise every step goes through the element's witness table.
public struct PersistentArray<Element: Equatable>: Equatable {
    /// Up to `nodeWidth` elements of the array, in order; a class, since copies share it.
    @usableFromInline final class Leaf {
        /// The first `count` slots hold elements of the array, and the rest repeat the first, since an inline array
        /// holds a value in every slot.
        @usableFromInline var elements: NodeSlots<Element>
        @usableFromInline let count: Int

        @inlinable init(_ elements: consuming Slots<Element>, count: consuming Int) {
            self.elements = NodeSlots(values: elements)
            self.count = count
        }

        @inlinable convenience init(_ elements: consuming Span<Element>) {
            self.init(Slots { slot in elements[slot < elements.count ? slot : 0] }, count: elements.count)
        }

        @inlinable init(copying leaf: borrowing Leaf) {
            elements = leaf.elements.copy()
            count = leaf.count
        }
    }

    /// Up to `nodeWidth` nodes of the level below, in order; a class, since copies share it.
    @usableFromInline final class Branch {
        /// The nodes below, and nil in each slot past `count`.
        @usableFromInline var children: NodeSlots<Child?>
        @usableFromInline let count: Int

        @inlinable init(_ children: consuming Slots<Child?>, count: consuming Int) {
            self.children = NodeSlots(values: children)
            self.count = count
        }

        @inlinable convenience init(_ children: consuming ArraySlice<Child>) {
            let start = children.startIndex
            self.init(Slots { slot in slot < children.count ? children[start + slot] : nil }, count: children.count)
        }

        @inlinable init(copying branch: borrowing Branch) {
            children = branch.children.copy()
            count = branch.count
        }
    }

    /// A node below a branch: a leaf in a branch just above the leaves, and a branch in any other.
    @usableFromInline enum Child {
        case leaf(Leaf)
        case branch(Branch)

        /// The node itself, which tells whether two arrays share it.
        @inlinable var node: AnyObject {
            switch self {
            case .leaf(let leaf):
                leaf
            case .branch(let branch):
                branch
            }
        }
    }

    public let count: Int
    /// The elements in order, filling the leaves from the first. An array with no elements has a root with no leaves.
    @usableFromInline var root: Branch
    /// How far an index shifts right to give the root's child that holds it.
    @usableFromInline let rootShift: Int

    /// How many slots a node holds.
    @inlinable static var nodeWidth: Int { Slots<Int>.count }
    /// The bits of an index that each level of nodes takes.
    @inlinable static var bitsPerLevel: Int { nodeWidth.trailingZeroBitCount }
    /// The bits of an index that pick a slot in a node.
    @inlinable static var indexMask: Int { nodeWidth - 1 }

    @inlinable public init(_ elements: borrowing [Element]) {
        count = elements.count

        // Fill the leaves in order, then each level of branches above them, until one branch holds the rest.
        let span = elements.span
        var level: [Child] = []
        for start in stride(from: 0, to: count, by: Self.nodeWidth) {
            level.append(.leaf(Leaf(span.extracting(start..<min(start + Self.nodeWidth, count)))))
        }
        var shift = Self.bitsPerLevel
        while level.count > Self.nodeWidth {
            let below = level
            level = stride(from: 0, to: below.count, by: Self.nodeWidth).map { start in
                .branch(Branch(below[start..<min(start + Self.nodeWidth, below.count)]))
            }
            shift += Self.bitsPerLevel
        }
        root = Branch(level[...])
        rootShift = shift
    }

    @inlinable public subscript(index: Int) -> Element {
        get {
            precondition(0 <= index && index < count, "index out of range")
            var branch = root
            var shift = rootShift
            while true {
                switch branch.children.values[(index >> shift) & Self.indexMask]! {
                case .leaf(let leaf):
                    return leaf.elements.values[index & Self.indexMask]
                case .branch(let child):
                    branch = child
                    shift -= Self.bitsPerLevel
                }
            }
        }
        set {
            // A write that changes nothing is skipped, since it would copy nodes that other copies share.
            guard self[index] != newValue else {
                return
            }
            Self.replace(at: index, with: newValue, in: &root, shift: rootShift)
        }
    }

    /// Combines the elements at each index. Shared parts are kept as they are, so `combine(x, x)` must be `x`.
    @inlinable public func merged(
        with other: borrowing Self,
        combining combine: borrowing (Element, Element) -> Element
    ) -> Self {
        precondition(count == other.count, "merged arrays have one count")
        var merged = self
        merged.root = Self.merged(root, other.root, shift: rootShift, combine)
        return merged
    }

    @inlinable public static func == (first: borrowing Self, second: borrowing Self) -> Bool {
        first.count == second.count && equal(first.root, second.root)
    }

    /// The indices at which this array and `other` hold different elements, in increasing order.
    @inlinable public func indices(differingFrom other: borrowing Self) -> [Int] {
        precondition(count == other.count, "compared arrays have one count")
        var indices: [Int] = []
        Self.addIndices(differingBetween: root, other.root, from: 0, shift: rootShift, to: &indices)
        return indices
    }

    /// Sets the element at `index` under `branch`, whose children hold an index shifted right by `shift`.
    @inlinable static func replace(
        at index: borrowing Int,
        with element: consuming Element,
        in branch: inout Branch,
        shift: borrowing Int
    ) {
        // A node another copy shares is copied first, so the change reaches this copy alone.
        if !isKnownUniquelyReferenced(&branch) {
            branch = Branch(copying: branch)
        }

        // Taking the child out of its slot drops the branch's reference to it, so a child no copy shares is unique.
        let slot = (index >> shift) & Self.indexMask
        switch branch.children.values[slot].take()! {
        case .leaf(var leaf):
            if !isKnownUniquelyReferenced(&leaf) {
                leaf = Leaf(copying: leaf)
            }
            leaf.elements.values[index & Self.indexMask] = element
            branch.children.values[slot] = .leaf(leaf)
        case .branch(var child):
            replace(at: index, with: element, in: &child, shift: shift - Self.bitsPerLevel)
            branch.children.values[slot] = .branch(child)
        }
    }

    /// The branch holding the combined elements of `first` and `second`, branches at the same place in two arrays,
    /// whose children hold an index shifted right by `shift`.
    @inlinable static func merged(
        _ first: consuming Branch,
        _ second: consuming Branch,
        shift: consuming Int,
        _ combine: borrowing (Element, Element) -> Element,
    ) -> Branch {
        if first === second {
            return first
        }
        let children = first.children.reading { firstChildren in
            second.children.reading { secondChildren in
                mergedSlots(firstChildren, secondChildren, count: first.count, isSame: { $0?.node === $1?.node }) {
                    merged($0!, $1!, shift: shift, combine)
                }
            }
        }
        return switch children {
        case .first:
            first
        case .second:
            second
        case .new(let children):
            Branch(children, count: first.count)
        }
    }

    /// The node holding the combined elements of `first` and `second`, children at the same place in two arrays of
    /// branches whose children hold an index shifted right by `shift`.
    @inlinable static func merged(
        _ first: consuming Child,
        _ second: consuming Child,
        shift: borrowing Int,
        _ combine: borrowing (Element, Element) -> Element,
    ) -> Child {
        switch (first, second) {
        case (.leaf(let first), .leaf(let second)):
            .leaf(merged(first, second, combine))
        case (.branch(let first), .branch(let second)):
            .branch(merged(first, second, shift: shift - Self.bitsPerLevel, combine))
        default:
            preconditionFailure("arrays of one count have nodes of one shape")
        }
    }

    /// The leaf holding the combined elements of `first` and `second`, leaves at the same place in two arrays.
    @inlinable static func merged(
        _ first: consuming Leaf,
        _ second: consuming Leaf,
        _ combine: borrowing (Element, Element) -> Element
    ) -> Leaf {
        if first === second {
            return first
        }
        let elements = first.elements.reading { firstElements in
            second.elements.reading { secondElements in
                mergedSlots(firstElements, secondElements, count: first.count, isSame: ==, combining: combine)
            }
        }
        return switch elements {
        case .first:
            first
        case .second:
            second
        case .new(let elements):
            Leaf(elements, count: first.count)
        }
    }

    /// Adds to `indices`, in increasing order, the indices at which `first` and `second` hold different elements:
    /// branches at the same place in two arrays of one count, whose first index is `start`, and whose children hold an
    /// index shifted right by `shift`. A node the two share holds the same elements, so the walk skips it.
    @inlinable static func addIndices(
        differingBetween first: consuming Branch,
        _ second: consuming Branch,
        from start: consuming Int,
        shift: consuming Int,
        to indices: inout [Int],
    ) {
        if first === second {
            return
        }
        first.children.reading { firstChildren in
            second.children.reading { secondChildren in
                for slot in 0..<first.count {
                    let childStart = start + (slot << shift)
                    switch (firstChildren[slot]!, secondChildren[slot]!) {
                    case (.leaf(let firstLeaf), .leaf(let secondLeaf)):
                        addIndices(differingBetween: firstLeaf, secondLeaf, from: childStart, to: &indices)
                    case (.branch(let firstBranch), .branch(let secondBranch)):
                        let childShift = shift - Self.bitsPerLevel
                        addIndices(
                            differingBetween: firstBranch,
                            secondBranch,
                            from: childStart,
                            shift: childShift,
                            to: &indices
                        )
                    default:
                        preconditionFailure("arrays of one count have nodes of one shape")
                    }
                }
            }
        }
    }

    /// Adds to `indices`, in increasing order, the indices at which `first` and `second`, leaves at the same place in
    /// two arrays whose first index is `start`, hold different elements.
    @inlinable static func addIndices(
        differingBetween first: consuming Leaf,
        _ second: consuming Leaf,
        from start: consuming Int,
        to indices: inout [Int],
    ) {
        if first === second {
            return
        }
        first.elements.reading { firstElements in
            second.elements.reading { secondElements in
                for slot in 0..<first.count where firstElements[slot] != secondElements[slot] {
                    indices.append(start + slot)
                }
            }
        }
    }

    /// Whether `first` and `second`, branches at the same place in two arrays of one count, hold equal elements.
    @inlinable static func equal(_ first: consuming Branch, _ second: consuming Branch) -> Bool {
        if first === second {
            return true
        }
        return first.children.reading { firstChildren in
            second.children.reading { secondChildren in
                slotsMatch(firstChildren, secondChildren, count: first.count) { equal($0!, $1!) }
            }
        }
    }

    /// Whether `first` and `second`, children at the same place in two arrays of one count, hold equal elements.
    @inlinable static func equal(_ first: consuming Child, _ second: consuming Child) -> Bool {
        switch (first, second) {
        case (.leaf(let first), .leaf(let second)):
            equal(first, second)
        case (.branch(let first), .branch(let second)):
            equal(first, second)
        default:
            preconditionFailure("arrays of one count have nodes of one shape")
        }
    }

    /// Whether `first` and `second`, leaves at the same place in two arrays, hold equal elements.
    @inlinable static func equal(_ first: consuming Leaf, _ second: consuming Leaf) -> Bool {
        if first === second {
            return true
        }
        return first.elements.reading { firstElements in
            second.elements.reading { secondElements in
                slotsMatch(firstElements, secondElements, count: first.count, by: ==)
            }
        }
    }
}

/// The slots of a node, held in the node itself, so each node takes one allocation. A change copies a node at each
/// level, and a dataflow state takes a change in nearly every block it crosses, so narrow nodes keep that copy small.
@usableFromInline typealias Slots<Slot> = [8 of Slot]

/// A node's slots. Noncopyable, so `reading` borrows them without retaining any, where a read of a class's copyable
/// property copies the slots and retains each.
@usableFromInline struct NodeSlots<Slot>: ~Copyable {
    @usableFromInline var values: Slots<Slot>

    @inlinable init(values: consuming Slots<Slot>) {
        self.values = values
    }

    @inlinable func reading<Result>(_ read: borrowing (Span<Slot>) -> Result) -> Result {
        read(values.span)
    }

    /// The same slots, for a copy of the node that another array can change.
    @inlinable func copy() -> Self {
        let slots = values.span
        return NodeSlots(values: Slots { slots[$0] })
    }
}

/// What merging the slots of two nodes gives: the slots of one of them as they are, or new slots unlike either's.
@usableFromInline enum MergedSlots<Slot> {
    case first
    case second
    case new(Slots<Slot>)
}

/// Combines the first `count` slots of two nodes, leaving slots that match each other as they are. The result is
/// one node's slots where it matches that node by `isSame`, and new slots from the first slot where it matches neither.
@inlinable func mergedSlots<Slot>(
    _ first: consuming Span<Slot>,
    _ second: consuming Span<Slot>,
    count: consuming Int,
    isSame: borrowing (Slot, Slot) -> Bool,
    combining combine: borrowing (Slot, Slot) -> Slot,
) -> MergedSlots<Slot> {
    var matchesFirst = true
    var matchesSecond = true
    for slot in 0..<count where !isSame(first[slot], second[slot]) {
        let combined = combine(first[slot], second[slot])
        let stillMatchesFirst = matchesFirst && isSame(combined, first[slot])
        let stillMatchesSecond = matchesSecond && isSame(combined, second[slot])
        guard stillMatchesFirst || stillMatchesSecond else {
            // The new slots keep the matched node's where the two nodes' match, and combine them from here on where
            // they differ. One initializer gives every slot, so the node takes them without copying each again.
            let matched = matchesFirst ? first : second
            return .new(Slots { index in
                if index == slot {
                    combined
                } else if index < slot || index >= count || isSame(first[index], second[index]) {
                    matched[index]
                } else {
                    combine(first[index], second[index])
                }
            })
        }
        matchesFirst = stillMatchesFirst
        matchesSecond = stillMatchesSecond
    }
    return matchesFirst ? .first : .second
}

/// Whether the first `count` slots of two nodes match in turn by `match`.
@inlinable func slotsMatch<Slot>(
    _ first: borrowing Span<Slot>,
    _ second: borrowing Span<Slot>,
    count: borrowing Int,
    by match: borrowing (Slot, Slot) -> Bool,
) -> Bool {
    for slot in 0..<count where !match(first[slot], second[slot]) {
        return false
    }
    return true
}
