/// A key of a persistent map, which alone decides where the map holds it.
protocol PersistentKey: Equatable, Sendable {
    /// A number that spreads the keys evenly, whatever keys a program gives rise to.
    var rank: UInt64 { get }

    /// Where this key comes from `other` in the one order of all keys, which puts two in the same place exactly where
    /// they are equal.
    func order(from other: borrowing Self) -> KeyOrder
}

/// Where one key comes from another in their order.
enum KeyOrder {
    case before
    case same
    case after
}

/// What a persistent map says of all of the values it holds together.
///
/// The map puts it together from parts of any size, so neither how they are grouped nor their order may change it.
protocol MapSummary<Value>: Sendable {
    associatedtype Value

    /// The summary of `value` alone.
    init(of value: borrowing Value)

    /// The summary of the values of this one and of those of `other`.
    func joined(with other: borrowing Self) -> Self
}

/// Says nothing of a map's values.
struct NoSummary<Value>: MapSummary {
    init(of value: borrowing Value) {}

    func joined(with other: borrowing NoSummary) -> NoSummary {
        copy other
    }
}

/// A persistent map that says nothing of all of its values together.
typealias PersistentMap<Key: PersistentKey, Value: Equatable & Sendable> = SummarizedMap<Key, Value, NoSummary<Value>>

/// What an analysis holds for some of the keys it may meet, in the order of the keys. Copies share what none of them
/// changed. So finding or changing what a key has takes only a path to it, and merging or comparing copies takes only
/// what differs between them.
///
/// The keys lie in a binary tree in their order. Each has a rank that it alone decides, and lies above every key of a
/// lower rank. So one set of keys always forms one tree, whatever the order it came in, and that tree is about as
/// shallow as a balanced one.
///
/// Each node also keeps the summary of the values under it, so the map gives that of all of them at once.
struct SummarizedMap<Key: PersistentKey, Value: Equatable & Sendable, Summary: MapSummary<Value>>: Equatable {
    /// A key and what the map holds for it.
    typealias Entry = (key: Key, value: Value)
    /// What a merged map holds for a key that only one side holds, by the key and that side's value; nil to leave the
    /// key out.
    typealias LoneRule = (Key, Value) -> Value?

    /// Gives the summary of some values once one of them has changed, from what it was before, from what that value
    /// alone or with others came to before the change and comes to now, and from the summaries of the rest.
    typealias SummaryUpdate = (_ old: Summary, _ changed: (from: Summary, to: Summary), _ rest: [Summary]) -> Summary

    /// A key and what the map holds for it; a class, since copies share it. Only a node that nothing else shares
    /// changes, as the storage of an array does, so maps that share one may lie in different threads.
    ///
    /// The compiler has each access to `value` check, as code runs, that no other overlaps it, since `change` lends it
    /// where it lies. `before` and `after` need none, since the methods that lend them take them out first.
    private final class Node: @unchecked Sendable {
        let key: Key
        let rank: UInt64
        var value: Value
        /// The keys under this one that come before it, and those that come after it.
        private(set) var before: Node?
        private(set) var after: Node?
        /// How many keys the tree under this node holds, its own included.
        private(set) var count: Int
        /// What the values that the tree under this node holds, its own included, come to.
        private(set) var summary: Summary

        init(
            _ key: consuming Key,
            _ value: consuming Value,
            rank: consuming UInt64,
            before: consuming Node?,
            after: consuming Node?,
        ) {
            (count, summary) = Self.total(of: value, before: before, after: after)
            self.key = key
            self.value = value
            self.rank = rank
            self.before = before
            self.after = after
        }

        /// A copy of `node`, over the same keys.
        init(copying node: borrowing Node) {
            key = node.key
            value = node.value
            rank = node.rank
            before = node.before
            after = node.after
            count = node.count
            summary = node.summary
        }

        /// Puts the keys that come before this one, and those that come after it, under it.
        func hold(before: consuming Node?, after: consuming Node?) {
            self.before = before
            self.after = after
            summarize()
        }

        /// Brings what the node says of the tree under it level with a change to its value or its keys.
        func summarize() {
            (count, summary) = Self.total(of: value, before: before, after: after)
        }

        /// Brings the summary level with a change to the value of one key under the node, which took the summary of the
        /// part that the key lies in from `old` to `new`, where `rest` holds those of the node's other parts. `update`
        /// gives the summary.
        func summarize(
            updating update: borrowing SummaryUpdate,
            from old: borrowing Summary,
            to new: borrowing Summary,
            besides rest: borrowing [Summary?],
        ) {
            summary = update(summary, (from: copy old, to: copy new), rest.compactMap(\.self))
        }

        /// How many keys a node with `value` over other keys holds, and what their values come to.
        private static func total(
            of value: borrowing Value,
            before: borrowing Node?,
            after: borrowing Node?,
        ) -> (count: Int, summary: Summary) {
            var total = (count: 1, summary: Summary(of: value))
            if let before = copy before {
                total = (total.count + before.count, total.summary.joined(with: before.summary))
            }
            if let after = copy after {
                total = (total.count + after.count, total.summary.joined(with: after.summary))
            }
            return total
        }

        /// The same key with `value`, over other keys; the node itself where nothing changes.
        func with(_ value: consuming Value, before: consuming Node?, after: consuming Node?) -> Node {
            if before === self.before, after === self.after, value == self.value {
                return self
            }
            return Node(key, value, rank: rank, before: before, after: after)
        }

        /// Lends `change` the keys that come before this one, which the node doesn't hold meanwhile.
        func changeBefore(_ change: borrowing (inout Node?) -> Void) {
            var keys = before.take()
            change(&keys)
            hold(before: keys, after: after)
        }

        /// Lends `change` the keys that come before this one, as `changeBefore` does, to change the value of one of
        /// them, and has `update` give the summary.
        func changeValueBefore(updating update: borrowing SummaryUpdate, _ change: borrowing (inout Node?) -> Void) {
            guard let old = before?.summary else {
                preconditionFailure("only a value that a tree holds is replaced in it")
            }
            var keys = before.take()
            change(&keys)
            before = keys
            let rest = [Summary(of: value), after?.summary]
            summarize(updating: update, from: old, to: keys?.summary ?? old, besides: rest)
        }

        /// Lends `change` the keys that come after this one, as `changeAfter` does, to change the value of one of them,
        /// and has `update` give the summary.
        func changeValueAfter(updating update: borrowing SummaryUpdate, _ change: borrowing (inout Node?) -> Void) {
            guard let old = after?.summary else {
                preconditionFailure("only a value that a tree holds is replaced in it")
            }
            var keys = after.take()
            change(&keys)
            after = keys
            let rest = [Summary(of: value), before?.summary]
            summarize(updating: update, from: old, to: keys?.summary ?? old, besides: rest)
        }

        /// Lends `change` the keys that come after this one, which the node doesn't hold meanwhile.
        func changeAfter(_ change: borrowing (inout Node?) -> Void) {
            var keys = after.take()
            change(&keys)
            hold(before: before, after: keys)
        }

        /// Whether this key lies above that of `other` in a tree that holds both.
        func outranks(_ other: borrowing Node) -> Bool {
            rank == other.rank ? key.order(from: other.key) == .before : rank > other.rank
        }
    }

    private var root: Node?

    /// A map that holds nothing.
    init() {}

    var isEmpty: Bool { root == nil }

    /// How many keys the map holds something for.
    var count: Int { root?.count ?? 0 }

    /// What all of the values come to, or nil where the map holds none.
    var summary: Summary? { root?.summary }

    /// What the map holds for `key`, or nil where it holds nothing.
    subscript(key: Key) -> Value? {
        get {
            var next = root
            while let node = next {
                switch key.order(from: node.key) {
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
            guard self[key] != newValue else {
                return
            }

            // Hold the value, or forget the key where there is none.
            if let newValue {
                put(newValue, at: key)
            } else {
                Self.remove(key, under: &root)
            }
        }
    }

    /// Holds `value` for `key`. The nodes that lead to the key stop being shared even where the map holds that already,
    /// which a write through the subscript looks for first.
    mutating func put(_ value: consuming Value, at key: consuming Key) {
        let rank = key.rank
        Self.put(Node(key, value, rank: rank, before: nil, after: nil), under: &root)
    }

    /// Lends `change` what the map holds for `key` to change where it lies, or `initial`, which the map then holds,
    /// where it holds nothing. So a value that keeps its own storage, such as a dictionary, copies it only where
    /// another map shares the value. The nodes that lead to the key stop being shared even where nothing changes.
    mutating func change(
        at key: borrowing Key,
        startingFrom initial: consuming Value,
        _ change: borrowing (inout Value) -> Void,
    ) {
        // The key has a place in the tree once the map holds something for it.
        if self[copy key] == nil {
            put(initial, at: copy key)
        }
        Self.change(key, under: &root, change)
    }

    /// Holds `value` for `key`, which the map holds something for already. `update` gives the summaries that change,
    /// for a caller that can tell what the new value adds to one without joining them all again.
    mutating func replace(
        at key: borrowing Key,
        with value: consuming Value,
        updating update: borrowing SummaryUpdate,
    ) {
        Self.replace(key, with: value, under: &root, updating: update)
    }

    /// The first key, in their order, and what the map holds for it.
    var first: Entry? {
        var first = root
        while let before = first?.before {
            first = before
        }
        return first.map { ($0.key, $0.value) }
    }

    /// The keys, in their order.
    var keys: [Key] { entries(after: { _ in false }, while: { _ in true }).map(\.key) }

    /// Whether the two maps are copies of one that neither changed. Two that aren't may still hold the same.
    func isCopy(of other: borrowing Self) -> Bool {
        root === other.root
    }

    /// The first key, in their order, that `isPast` picks, and what the map holds for it. It picks each key that comes
    /// after one it picks.
    func first(where isPast: borrowing (Key) -> Bool) -> Entry? {
        var first: Node?
        var next = root
        while let node = next {
            if isPast(node.key) {
                first = node
                next = node.before
            } else {
                next = node.after
            }
        }
        return first.map { ($0.key, $0.value) }
    }

    /// The keys that lie together after those that `isBefore` picks, for as long as `isInside` picks them, and what the
    /// map holds for each, in the order of the keys.
    func entries(after isBefore: borrowing (Key) -> Bool, while isInside: borrowing (Key) -> Bool) -> [Entry] {
        var entries: [Entry] = []
        Self.addEntries(under: root, after: isBefore, while: isInside, to: &entries)
        return entries
    }

    /// Each of `keys`, which come in their order, that the map holds something for, and what it holds. The searches
    /// this takes grow with the fewer of the keys and the entries.
    func entries(among keys: borrowing [Key]) -> [Entry] {
        var entries: [Entry] = []
        var index = 0
        while index < keys.count {
            // Go to the first entry from the next key on.
            let next = first { [key = keys[index]] in $0.order(from: key) != .before }
            guard let next else {
                break
            }

            // Take it where it is of that key, or go on from the first key that may be its own.
            if next.key == keys[index] {
                entries.append(next)
                index += 1
            } else {
                index = Self.firstIndex(in: keys, notBefore: next.key)
            }
        }
        return entries
    }

    /// Forgets the keys that lie together after those that `isBefore` picks, for as long as `isInside` picks them.
    mutating func removeAll(after isBefore: borrowing (Key) -> Bool, while isInside: borrowing (Key) -> Bool) {
        // A map that holds none of them goes on sharing all it shares.
        guard let first = first(where: { !isBefore($0) }), isInside(first.key) else {
            return
        }

        // Join those that `isBefore` picks to the ones that come after the last that `isInside` picks.
        let (before, rest) = Self.split(root, where: isBefore)
        let (_, after) = Self.split(rest, where: isInside)
        root = Self.joined(before, after)
    }

    /// Whether `matches` picks some key by what the map holds for it.
    func contains(where matches: borrowing (Key, Value) -> Bool) -> Bool {
        Self.contains(under: root, where: matches)
    }

    /// Combines what two maps hold: `both` combines the values of a key that each holds, or leaves it out with nil,
    /// and the others give what the merged map holds for a key that only one side does, which stays as it is where its
    /// side has no rule. Keys the two share are kept as they are, so `both(x, x)` must be `x`.
    func merged(
        with other: borrowing Self,
        both: borrowing (Value, Value) -> Value?,
        onlyInFirst: borrowing LoneRule? = nil,
        onlyInSecond: borrowing LoneRule? = nil,
    ) -> Self {
        var merged = self
        merged.root = Self.merged(root, other.root, both: both, onlyInFirst: onlyInFirst, onlyInSecond: onlyInSecond)
        return merged
    }

    /// The keys that both maps hold, each with what `both` gives for its values, or left out where that is nil. The
    /// work grows with the smaller map, and keys the two share are kept as they are, so `both(x, x)` must be `x`.
    func common(with other: borrowing Self, both: borrowing (Value, Value) -> Value?) -> Self {
        var common = self
        common.root = Self.common(root, other.root, both: both)
        return common
    }

    /// The keys that this map holds, but for those that `other` holds the same for. A key for which the two differ has
    /// what `both` gives for its values, or is left out where that is nil, as it must be where they are equal.
    func subtracting(_ other: borrowing Self, both: borrowing (Value, Value) -> Value?) -> Self {
        var rest = self
        rest.root = Self.without(root, other.root, both: both)
        return rest
    }

    static func == (first: borrowing Self, second: borrowing Self) -> Bool {
        equal(first.root, second.root)
    }

    /// The index of the first of `keys`, which come in their order, that doesn't come before `key`, or their count.
    private static func firstIndex(in keys: borrowing [Key], notBefore key: borrowing Key) -> Int {
        var (low, high) = (0, keys.count)
        while low < high {
            let middle = (low + high) / 2
            if keys[middle].order(from: key) == .before {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// Puts `entry`, a node over no others, in the tree under `root`, in place of the one for the same key where there
    /// is one.
    private static func put(_ entry: consuming Node, under root: inout Node?) {
        guard var node = root.take() else {
            root = entry
            return
        }

        // The key goes above the first node on the way to its place that it outranks, and in none of the tree under
        // that node, which holds only keys of lower ranks.
        let order = entry.key.order(from: node.key)
        if order != .same, entry.outranks(node) {
            let (before, _, after) = split(node, around: entry.key)
            entry.hold(before: before, after: after)
            root = entry
            return
        }

        // A node on the way changes to lead to the key.
        makeUnique(&node)
        switch order {
        case .same:
            node.value = entry.value
            node.summarize()
        case .before:
            node.changeBefore { [entry] before in put(entry, under: &before) }
        case .after:
            node.changeAfter { [entry] after in put(entry, under: &after) }
        }
        root = node
    }

    /// Makes `change` to the value of `key`, which the tree under `root` holds.
    private static func change(
        _ key: borrowing Key,
        under root: inout Node?,
        _ change: borrowing (inout Value) -> Void,
    ) {
        guard var node = root.take() else {
            preconditionFailure("only a value that a tree holds changes in it")
        }

        // A node on the way changes to lead to the value.
        makeUnique(&node)
        switch key.order(from: node.key) {
        case .same:
            change(&node.value)
            node.summarize()
        case .before:
            node.changeBefore { [key = copy key] before in Self.change(key, under: &before, change) }
        case .after:
            node.changeAfter { [key = copy key] after in Self.change(key, under: &after, change) }
        }
        root = node
    }

    /// Puts `value` in place of the one for `key`, which the tree under `root` holds, with the summaries that `update`
    /// gives.
    private static func replace(
        _ key: borrowing Key,
        with value: consuming Value,
        under root: inout Node?,
        updating update: borrowing SummaryUpdate,
    ) {
        guard var node = root.take() else {
            preconditionFailure("only a value that a tree holds is replaced in it")
        }

        // A node on the way changes to lead to the value.
        makeUnique(&node)
        switch key.order(from: node.key) {
        case .same:
            let old = Summary(of: node.value)
            node.value = value
            let new = Summary(of: node.value)
            node.summarize(updating: update, from: old, to: new, besides: [node.before?.summary, node.after?.summary])
        case .before:
            node.changeValueBefore(updating: update) { [key = copy key, value] in
                replace(key, with: value, under: &$0, updating: update)
            }
        case .after:
            node.changeValueAfter(updating: update) { [key = copy key, value] in
                replace(key, with: value, under: &$0, updating: update)
            }
        }
        root = node
    }

    /// Takes `key`, which the tree under `root` holds, out of the tree.
    private static func remove(_ key: borrowing Key, under root: inout Node?) {
        guard var node = root.take() else {
            preconditionFailure("only a key that a tree holds is taken out of it")
        }

        // A node on the way changes to lead to the rest.
        switch key.order(from: node.key) {
        case .same:
            root = joined(node.before, node.after)
            return
        case .before:
            makeUnique(&node)
            node.changeBefore { [key = copy key] before in remove(key, under: &before) }
        case .after:
            makeUnique(&node)
            node.changeAfter { [key = copy key] after in remove(key, under: &after) }
        }
        root = node
    }

    /// Copies `node` where something else shares it, so that a change to it reaches this map alone.
    private static func makeUnique(_ node: inout Node) {
        if !isKnownUniquelyReferenced(&node) {
            node = Node(copying: node)
        }
    }

    /// The keys of the tree under `node` that `isBefore` picks, and the others. It picks each key that comes before one
    /// it picks.
    private static func split(
        _ node: consuming Node?,
        where isBefore: borrowing (Key) -> Bool,
    ) -> (before: Node?, after: Node?) {
        guard let node else {
            return (nil, nil)
        }
        if isBefore(node.key) {
            let (before, after) = split(node.after, where: isBefore)
            return (node.with(node.value, before: node.before, after: before), after)
        }
        let (before, after) = split(node.before, where: isBefore)
        return (before, node.with(node.value, before: after, after: node.after))
    }

    /// The keys of the tree under `node` before `key`, that key where the tree holds it, and the keys after it.
    private static func split(
        _ node: consuming Node?,
        around key: borrowing Key,
    ) -> (before: Node?, entry: Node?, after: Node?) {
        guard let node else {
            return (nil, nil, nil)
        }
        switch key.order(from: node.key) {
        case .same:
            return (node.before, node, node.after)
        case .before:
            let (before, entry, after) = split(node.before, around: key)
            return (before, entry, node.with(node.value, before: after, after: node.after))
        case .after:
            let (before, entry, after) = split(node.after, around: key)
            return (node.with(node.value, before: node.before, after: before), entry, after)
        }
    }

    /// The tree of the keys under `first` and those under `second`, which all come after them.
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

    /// The tree that merges the keys under `first` and those under `second`, or one of the two where it holds the same.
    private static func merged(
        _ first: consuming Node?,
        _ second: consuming Node?,
        both: borrowing (Value, Value) -> Value?,
        onlyInFirst: borrowing LoneRule?,
        onlyInSecond: borrowing LoneRule?,
    ) -> Node? {
        // Keys that the two share stay as they are, and those that only one side holds follow its rule.
        guard first !== second else {
            return first
        }
        guard let first else {
            return second.flatMap { changed($0, onlyInSecond) }
        }
        guard let second else {
            return changed(first, onlyInFirst)
        }

        // The key of the highest rank lies above all the others, and tells which of them come before it.
        let top = first.key == second.key || first.outranks(second) ? first.key : second.key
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

        // Put that key over what the others come to, as the node of a side that holds the same where there is one.
        switch (inFirst.entry, inSecond.entry) {
        case (let entry?, let other?):
            // The keys on the way to one that differs hold the same on both sides, and combining values may cost more
            // than comparing them.
            guard let value = entry.value == other.value ? entry.value : both(entry.value, other.value) else {
                return joined(before, after)
            }
            let merged = entry.with(value, before: before, after: after)
            return merged === entry ? merged : other.with(value, before: before, after: after)
        case (let entry?, nil):
            return changed(entry, onlyInFirst, before: before, after: after)
        case (nil, let entry?):
            return changed(entry, onlyInSecond, before: before, after: after)
        case (nil, nil):
            preconditionFailure("the key comes from one of the two trees")
        }
    }

    /// The tree of the keys under both `first` and `second`, each with what `both` gives for its values.
    private static func common(
        _ first: consuming Node?,
        _ second: consuming Node?,
        both: borrowing (Value, Value) -> Value?,
    ) -> Node? {
        guard first !== second else {
            return first
        }
        guard let first, let second else {
            return nil
        }

        // The key of the highest rank tells which of the others come before it.
        let top = first.key == second.key || first.outranks(second) ? first.key : second.key
        let inFirst = split(first, around: top)
        let inSecond = split(second, around: top)
        let before = common(inFirst.before, inSecond.before, both: both)
        let after = common(inFirst.after, inSecond.after, both: both)
        guard let entry = inFirst.entry, let other = inSecond.entry else {
            return joined(before, after)
        }
        let value = entry.value == other.value ? entry.value : both(entry.value, other.value)
        let common = tree(of: entry, holding: value, before: before, after: after)
        return common === entry ? common : tree(of: other, holding: value, before: before, after: after)
    }

    /// The tree of the keys under `first`, but for those under `second`, with what `both` gives for a key under both.
    private static func without(
        _ first: consuming Node?,
        _ second: consuming Node?,
        both: borrowing (Value, Value) -> Value?,
    ) -> Node? {
        guard first !== second, let first else {
            return nil
        }
        guard let second else {
            return first
        }

        // The key of the highest rank tells which of the others come before it.
        let top = first.key == second.key || first.outranks(second) ? first.key : second.key
        let inFirst = split(first, around: top)
        let inSecond = split(second, around: top)
        let before = without(inFirst.before, inSecond.before, both: both)
        let after = without(inFirst.after, inSecond.after, both: both)
        guard let entry = inFirst.entry else {
            return joined(before, after)
        }
        let value = if let other = inSecond.entry {
            both(entry.value, other.value)
        } else {
            entry.value
        }
        return tree(of: entry, holding: value, before: before, after: after)
    }

    /// The tree under `node` with what `rule` gives for each key in place of its value, or as it is without one.
    private static func changed(_ node: consuming Node, _ rule: borrowing LoneRule?) -> Node? {
        guard let rule = copy rule else {
            return node
        }
        return mapped(node, rule)
    }

    /// The tree under `node` with what `change` gives for each key in place of its value, without those it gives nil.
    private static func mapped(_ node: borrowing Node?, _ change: borrowing LoneRule) -> Node? {
        guard let node = copy node else {
            return nil
        }
        let value = change(node.key, node.value)
        return tree(of: node, holding: value, before: mapped(node.before, change), after: mapped(node.after, change))
    }

    /// The key of `node` with what `rule` gives in place of its value, or as it is without one, over the keys that
    /// come before and after it.
    private static func changed(
        _ node: borrowing Node,
        _ rule: borrowing LoneRule?,
        before: consuming Node?,
        after: consuming Node?,
    ) -> Node? {
        let value = if let rule = copy rule {
            rule(node.key, node.value)
        } else {
            node.value
        }
        return tree(of: node, holding: value, before: before, after: after)
    }

    /// The tree of the key of `node`, which holds `value`, over the keys that come before and after it, or of those
    /// alone where the value is nil.
    private static func tree(
        of node: borrowing Node,
        holding value: consuming Value?,
        before: consuming Node?,
        after: consuming Node?,
    ) -> Node? {
        guard let value else {
            return joined(before, after)
        }
        return node.with(value, before: before, after: after)
    }

    /// Whether `matches` picks some key of the tree under `node` by its value.
    private static func contains(under node: borrowing Node?, where matches: borrowing (Key, Value) -> Bool) -> Bool {
        guard let node = copy node else {
            return false
        }
        return matches(node.key, node.value) || contains(under: node.before, where: matches)
            || contains(under: node.after, where: matches)
    }

    /// Adds to `entries` those under `node` that lie together after the keys that `isBefore` picks, for as long as
    /// `isInside` picks them, in the order of the keys.
    private static func addEntries(
        under node: consuming Node?,
        after isBefore: borrowing (Key) -> Bool,
        while isInside: borrowing (Key) -> Bool,
        to entries: inout [Entry],
    ) {
        guard let node else {
            return
        }

        // Every key before this one comes too early where this one does, and every key after it too late.
        let isAfter = !isBefore(node.key)
        let isPicked = isAfter && isInside(node.key)
        if isAfter {
            addEntries(under: node.before, after: isBefore, while: isInside, to: &entries)
        }
        if isPicked {
            entries.append((node.key, node.value))
        }
        if isPicked || !isAfter {
            addEntries(under: node.after, after: isBefore, while: isInside, to: &entries)
        }
    }

    /// Whether the trees under `first` and `second` hold the same for the same keys, and so have one shape.
    private static func equal(_ first: consuming Node?, _ second: consuming Node?) -> Bool {
        if first === second {
            return true
        }
        guard let first, let second else {
            return false
        }
        return first.key == second.key && first.value == second.value
            && equal(first.before, second.before) && equal(first.after, second.after)
    }
}

extension UInt64 {
    /// This rank with `kind` and `index` mixed into all of its bits, as SplitMix64 mixes them.
    func mixed(with index: consuming UInt64, kind: consuming UInt64) -> UInt64 {
        var mixed = (self ^ index) &* 0x9E37_79B9_7F4A_7C15 &+ kind
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
