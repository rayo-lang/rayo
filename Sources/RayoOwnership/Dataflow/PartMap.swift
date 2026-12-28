import RayoIR

/// What an analysis holds for some of the parts of one value, by the steps that lead to each. Copies share what none of
/// them changed. So finding or changing a part takes only a path to it, and merging or comparing copies takes only what
/// differs between them.
///
/// The parts lie in a binary tree in the order of their steps, which puts those inside a part right after it. Each part
/// has a rank that its steps alone decide, and lies above every part of a lower rank. So one set of parts always forms
/// one tree, whatever the order it came in, and that tree is about as shallow as a balanced one.
struct PartMap<Value: Equatable & Sendable>: Equatable {
    /// What a merged map holds for a part that only one side holds, by the steps that lead to it and that side's value.
    typealias LoneRule = ([PlaceStep], Value) -> Value

    /// A part and what the map holds for it; a class, since copies share it. Only a node that nothing else shares
    /// changes, as the storage of an array does, so maps that share one may lie in different threads.
    private final class Node: @unchecked Sendable {
        let steps: [PlaceStep]
        let rank: UInt64
        var value: Value
        /// The parts under this one that come before it, and those that come after it.
        var before: Node?
        var after: Node?

        init(
            _ steps: consuming [PlaceStep],
            _ value: consuming Value,
            rank: consuming UInt64,
            before: consuming Node?,
            after: consuming Node?,
        ) {
            self.steps = steps
            self.value = value
            self.rank = rank
            self.before = before
            self.after = after
        }

        /// The same part with `value`, over other parts; the node itself where nothing changes.
        func with(_ value: consuming Value, before: consuming Node?, after: consuming Node?) -> Node {
            if before === self.before, after === self.after, value == self.value {
                return self
            }
            return Node(steps, value, rank: rank, before: before, after: after)
        }

        /// Whether this part lies above `other` in a tree that holds both.
        func outranks(_ other: borrowing Node) -> Bool {
            rank == other.rank ? steps.lexicographicallyPrecedes(other.steps) : rank > other.rank
        }
    }

    private var root: Node?

    /// A map that holds nothing.
    init() {}

    var isEmpty: Bool { root == nil }

    /// What the map holds for the part that `steps` lead to, or nil where it holds nothing.
    subscript(steps: [PlaceStep]) -> Value? {
        get {
            var next = root
            while let node = next {
                switch StepOrder(of: steps, from: node.steps) {
                case .same:
                    return node.value
                case .before:
                    next = node.before
                case .after:
                    next = node.after
                }
            }
            return nil
        }
        set {
            // A write that changes nothing leaves the map sharing all it shares.
            guard self[steps] != newValue else {
                return
            }
            if let newValue {
                put(newValue, at: steps)
            } else {
                Self.remove(steps, under: &root)
            }
        }
    }

    /// Holds `value` for the part that `steps` lead to. The nodes that lead to the part stop being shared even where the
    /// map holds that already, which a write through the subscript looks for first.
    mutating func put(_ value: consuming Value, at steps: consuming [PlaceStep]) {
        let rank = Self.rank(of: steps)
        Self.put(Node(steps, value, rank: rank, before: nil, after: nil), under: &root)
    }

    /// Forgets the part that `steps` lead to, and each part inside it.
    mutating func removeParts(from steps: borrowing [PlaceStep]) {
        // A map that holds none of them goes on sharing all it shares.
        guard self[copy steps] != nil || firstPart(inside: steps) != nil else {
            return
        }

        // They lie together, between those before the part and the first that its steps don't lead to.
        let (before, rest) = Self.split(root) { [steps = copy steps] in $0.lexicographicallyPrecedes(steps) }
        let (_, after) = Self.split(rest) { [steps = copy steps] in $0.starts(with: steps) }
        root = Self.joined(before, after)
    }

    /// The first part, in the order of steps, that the map holds something for inside the one that `steps` lead to.
    func firstPart(inside steps: borrowing [PlaceStep]) -> (steps: [PlaceStep], value: Value)? {
        // The first part after the one that `steps` lead to lies inside it, or no part does.
        let next = firstNode { [steps = copy steps] in steps.lexicographicallyPrecedes($0) }
        guard let next, next.steps.starts(with: steps) else {
            return nil
        }
        return (next.steps, next.value)
    }

    /// The first step after `last`, or the first of all where that is nil, that leads from the place `steps` lead to
    /// on to some part that the map holds something for.
    func step(leadingOnFrom steps: borrowing [PlaceStep], after last: consuming PlaceStep?) -> PlaceStep? {
        // The parts that `last` leads to lie together, right after the place it leads to.
        let passed = copy steps + (last.map { [$0] } ?? [])
        let next = firstNode { [isStart = last == nil] in
            passed.lexicographicallyPrecedes($0) && (isStart || !$0.starts(with: passed))
        }
        guard let next, next.steps.starts(with: steps) else {
            return nil
        }
        return next.steps[steps.count]
    }

    /// Each part that the map holds something for inside the one that `steps` lead to, in the order of steps.
    func parts(inside steps: borrowing [PlaceStep]) -> [(steps: [PlaceStep], value: Value)] {
        var parts: [(steps: [PlaceStep], value: Value)] = []
        Self.addParts(under: root, inside: steps, to: &parts)
        return parts
    }

    /// Combines what two maps hold: `both` combines the values of a part that each holds, and the others give what the
    /// merged map holds for a part that only one side does, which stays as it is where its side has no rule. Parts the
    /// two share are kept as they are, so `both(x, x)` must be `x`.
    func merged(
        with other: borrowing Self,
        both: borrowing (Value, Value) -> Value,
        onlyInFirst: borrowing LoneRule? = nil,
        onlyInSecond: borrowing LoneRule? = nil,
    ) -> Self {
        var merged = self
        merged.root = Self.merged(root, other.root, both: both, onlyInFirst: onlyInFirst, onlyInSecond: onlyInSecond)
        return merged
    }

    static func == (first: borrowing Self, second: borrowing Self) -> Bool {
        equal(first.root, second.root)
    }

    /// The first part whose steps `isPast` picks, which picks each part that comes after one it picks.
    private func firstNode(where isPast: borrowing ([PlaceStep]) -> Bool) -> Node? {
        var first: Node?
        var next = root
        while let node = next {
            if isPast(node.steps) {
                first = node
                next = node.before
            } else {
                next = node.after
            }
        }
        return first
    }

    /// A number that the steps to a part decide, spread evenly, whatever parts a program names.
    private static func rank(of steps: borrowing [PlaceStep]) -> UInt64 {
        steps.reduce(0) { rank, step in
            // Tell the kinds of steps apart, and the parts that each kind leads to.
            let (kind, index): (UInt64, UInt64) = switch step {
            case .field(let index):
                (1, UInt64(index))
            case .discriminant:
                (2, 0)
            case .payload(let variant, let position):
                (3, UInt64(variant.index) << 32 ^ UInt64(position))
            case .element(let index):
                (4, index)
            case .elementAt(let local):
                (5, UInt64(local.index))
            }

            // Mix each bit of them into all of the rank, as SplitMix64 does.
            var mixed = (rank ^ index) &* 0x9E37_79B9_7F4A_7C15 &+ kind
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// Puts `part`, a node over no others, in the tree under `root`, in place of the one for the same part where there
    /// is one.
    private static func put(_ part: consuming Node, under root: inout Node?) {
        guard var node = root.take() else {
            root = part
            return
        }

        // The part goes above the first node on the way to its place that it outranks, and in none of the tree under
        // that node, which holds only parts of lower ranks.
        let order = StepOrder(of: part.steps, from: node.steps)
        if order != .same, part.outranks(node) {
            let (before, _, after) = split(node, around: part.steps)
            part.before = before
            part.after = after
            root = part
            return
        }

        // A node on the way changes to lead to the part.
        makeUnique(&node)
        switch order {
        case .same:
            node.value = part.value
        case .before:
            put(part, under: &node.before)
        case .after:
            put(part, under: &node.after)
        }
        root = node
    }

    /// Takes the part that `steps` lead to, which the tree under `root` holds, out of the tree.
    private static func remove(_ steps: borrowing [PlaceStep], under root: inout Node?) {
        guard var node = root.take() else {
            preconditionFailure("only a part that a tree holds is taken out of it")
        }

        // A node on the way changes to lead to the rest.
        switch StepOrder(of: steps, from: node.steps) {
        case .same:
            root = joined(node.before, node.after)
            return
        case .before:
            makeUnique(&node)
            remove(steps, under: &node.before)
        case .after:
            makeUnique(&node)
            remove(steps, under: &node.after)
        }
        root = node
    }

    /// Copies `node` where something else shares it, so that a change to it reaches this map alone.
    private static func makeUnique(_ node: inout Node) {
        if !isKnownUniquelyReferenced(&node) {
            node = Node(node.steps, node.value, rank: node.rank, before: node.before, after: node.after)
        }
    }

    /// The parts of the tree under `node` that `isBefore` picks, and the others. It picks each part that comes before
    /// one it picks.
    private static func split(
        _ node: consuming Node?,
        where isBefore: borrowing ([PlaceStep]) -> Bool,
    ) -> (before: Node?, after: Node?) {
        guard let node else {
            return (nil, nil)
        }
        if isBefore(node.steps) {
            let (before, after) = split(node.after, where: isBefore)
            return (node.with(node.value, before: node.before, after: before), after)
        }
        let (before, after) = split(node.before, where: isBefore)
        return (before, node.with(node.value, before: after, after: node.after))
    }

    /// The parts of the tree under `node` before the one that `steps` lead to, that part where the tree holds it, and
    /// the parts after it.
    private static func split(
        _ node: consuming Node?,
        around steps: borrowing [PlaceStep],
    ) -> (before: Node?, part: Node?, after: Node?) {
        guard let node else {
            return (nil, nil, nil)
        }
        switch StepOrder(of: steps, from: node.steps) {
        case .same:
            return (node.before, node, node.after)
        case .before:
            let (before, part, after) = split(node.before, around: steps)
            return (before, part, node.with(node.value, before: after, after: node.after))
        case .after:
            let (before, part, after) = split(node.after, around: steps)
            return (node.with(node.value, before: node.before, after: before), part, after)
        }
    }

    /// The tree of the parts under `first` and those under `second`, which all come after them.
    private static func joined(_ first: consuming Node?, _ second: consuming Node?) -> Node? {
        guard let first else {
            return second
        }
        guard let second else {
            return first
        }
        return if first.outranks(second) {
            first.with(first.value, before: first.before, after: joined(first.after, second))
        } else {
            second.with(second.value, before: joined(first, second.before), after: second.after)
        }
    }

    /// The tree that merges the parts under `first` and those under `second`, or one of the two where it holds the
    /// same.
    private static func merged(
        _ first: consuming Node?,
        _ second: consuming Node?,
        both: borrowing (Value, Value) -> Value,
        onlyInFirst: borrowing LoneRule?,
        onlyInSecond: borrowing LoneRule?,
    ) -> Node? {
        // Parts that the two share stay as they are, and those that only one side holds follow its rule.
        guard first !== second else {
            return first
        }
        guard let first else {
            return second.map { changed($0, onlyInSecond) }
        }
        guard let second else {
            return changed(first, onlyInFirst)
        }

        // The part of the highest rank lies above all the others, and tells which of them come before it.
        let top = first.steps == second.steps || first.outranks(second) ? first.steps : second.steps
        let inFirst = split(first, around: top)
        let inSecond = split(second, around: top)
        let before = merged(
            inFirst.before,
            inSecond.before,
            both: both,
            onlyInFirst: onlyInFirst,
            onlyInSecond: onlyInSecond,
        )
        let after = merged(
            inFirst.after,
            inSecond.after,
            both: both,
            onlyInFirst: onlyInFirst,
            onlyInSecond: onlyInSecond,
        )

        // Put that part over what the others come to, as the node of a side that holds the same where there is one.
        switch (inFirst.part, inSecond.part) {
        case (let part?, let other?):
            let value = both(part.value, other.value)
            let merged = part.with(value, before: before, after: after)
            return merged === part ? merged : other.with(value, before: before, after: after)
        case (let part?, nil):
            let value = (copy onlyInFirst)?(top, part.value) ?? part.value
            return part.with(value, before: before, after: after)
        case (nil, let part?):
            let value = (copy onlyInSecond)?(top, part.value) ?? part.value
            return part.with(value, before: before, after: after)
        case (nil, nil):
            preconditionFailure("the part comes from one of the two trees")
        }
    }

    /// The tree under `node` with what `change` gives for each part in place of its value, or as it is without one.
    private static func changed(_ node: consuming Node, _ change: borrowing LoneRule?) -> Node {
        guard let change = copy change else {
            return node
        }
        return node.with(
            change(node.steps, node.value),
            before: node.before.map { changed($0, change) },
            after: node.after.map { changed($0, change) },
        )
    }

    /// Adds to `parts` those under `node` that lie inside the one that `steps` lead to, in the order of steps.
    private static func addParts(
        under node: consuming Node?,
        inside steps: borrowing [PlaceStep],
        to parts: inout [(steps: [PlaceStep], value: Value)],
    ) {
        guard let node else {
            return
        }

        // Every part before this one comes too early where this one does, and every part after it too late.
        let isAfter = steps.lexicographicallyPrecedes(node.steps)
        let isInside = isAfter && node.steps.starts(with: steps)
        if isAfter {
            addParts(under: node.before, inside: steps, to: &parts)
        }
        if isInside {
            parts.append((node.steps, node.value))
        }
        if isInside || !isAfter {
            addParts(under: node.after, inside: steps, to: &parts)
        }
    }

    /// Whether the trees under `first` and `second` hold the same for the same parts, and so have one shape.
    private static func equal(_ first: consuming Node?, _ second: consuming Node?) -> Bool {
        if first === second {
            return true
        }
        guard let first, let second else {
            return false
        }
        return first.steps == second.steps && first.value == second.value
            && equal(first.before, second.before) && equal(first.after, second.after)
    }
}

/// Where the part that some steps lead to comes from another in the order of their steps, found in one walk.
private enum StepOrder {
    case before
    case same
    case after

    init(of steps: borrowing [PlaceStep], from other: borrowing [PlaceStep]) {
        // The first step at which the two part ways decides. Most lead to fields, whose indices are quick to compare.
        for depth in 0..<min(steps.count, other.count) {
            if case .field(let index) = steps[depth], case .field(let otherIndex) = other[depth] {
                guard index == otherIndex else {
                    self = index < otherIndex ? .before : .after
                    return
                }
            } else if steps[depth] != other[depth] {
                self = steps[depth] < other[depth] ? .before : .after
                return
            }
        }

        // A part comes right before those inside it.
        self = if steps.count == other.count {
            .same
        } else {
            steps.count < other.count ? .before : .after
        }
    }
}
