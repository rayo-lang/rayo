/// Finds which types contain one another, by a depth-first search that follows each value a type holds once. Its time
/// grows with the number of types and of the values they hold.
struct ContainmentSearch: ~Copyable {
    /// A type on the search's way from the type it started at, each held by the one before it.
    private struct Step {
        var type: Int
        /// How many of the types that it holds the search has followed.
        var followedCount = 0
    }

    /// What the search knows of a type it has reached.
    private struct ReachedType {
        /// How many types the search reached before it.
        var order: Int
        /// The lowest order of a type found so far to be in its group.
        var lowestOrderInGroup: Int
        var isGrouped = false
    }

    /// The types that each type holds, each by its index.
    private let held: [[Int]]

    /// What is known of each type, by its index, nil for one not reached yet.
    private var reached: [ReachedType?]
    private var reachedCount = 0

    private var path: [Step] = []
    /// The types reached whose groups aren't complete, in the order they were reached.
    private var ungrouped: [Int] = []
    private var groups: [[Int]] = []

    private init(held: consuming [[Int]]) {
        reached = Array(repeating: nil, count: held.count)
        self.held = held
    }

    /// The types split into groups, where two types share a group when each contains the other, at any depth. A group
    /// comes after every other group that one of its types holds a type of. `held` gives the types that each type
    /// holds itself, and names each type by its index.
    static func groups(of held: borrowing [[Int]]) -> [[Int]] {
        var search = ContainmentSearch(held: copy held)
        for type in held.indices where search.reached[type] == nil {
            search.searchTypes(from: type)
        }
        return search.groups
    }

    /// Groups `start` and every type it contains that isn't grouped yet.
    private mutating func searchTypes(from start: borrowing Int) {
        // The path is an array in place of recursive calls, so types that nest deep take no more of the stack.
        reach(copy start)
        while let step = path.last {
            // Follow the next type that the last one on the path holds, or leave it once all are followed.
            if step.followedCount < held[step.type].count {
                path[path.count - 1].followedCount += 1
                follow(held[step.type][step.followedCount], heldBy: step.type)
            } else {
                path.removeLast()
                leave(step.type)
            }
        }
    }

    /// Adds `type`, reached for the first time, to the path.
    private mutating func reach(_ type: borrowing Int) {
        reached[type] = ReachedType(order: reachedCount, lowestOrderInGroup: reachedCount)
        reachedCount += 1
        ungrouped.append(copy type)
        path.append(Step(type: copy type))
    }

    /// Follows `type`, which `holder`, the last type on the path, holds.
    private mutating func follow(
        _ type: borrowing Int,
        heldBy holder: borrowing Int,
    ) {
        // A type not reached yet is searched next.
        guard let found = reached[type] else {
            reach(type)
            return
        }

        // Every ungrouped type contains the last one on the path, so one that it holds is in its group.
        if !found.isGrouped {
            lowerOrder(inGroupOf: holder, to: found.order)
        }
    }

    /// Completes the group of `type`, which has just left the path, where `type` is the first of the group reached.
    private mutating func leave(_ type: borrowing Int) {
        // Only a type that was reached can be on the path.
        guard let left = reached[type] else {
            preconditionFailure("a type on the path was reached")
        }

        // A type that shares its group with one reached before it isn't the group's first, so its holder is in the
        // group too.
        guard left.lowestOrderInGroup == left.order else {
            guard let holder = path.last else {
                preconditionFailure("the type a search starts from is the first of its group")
            }
            lowerOrder(inGroupOf: holder.type, to: left.lowestOrderInGroup)
            return
        }

        // The group is every ungrouped type reached from `type` on.
        guard let start = ungrouped.lastIndex(of: copy type) else {
            preconditionFailure("a type is ungrouped until its group is complete")
        }
        let group = Array(ungrouped[start...])
        ungrouped.removeSubrange(start...)
        for member in group {
            reached[member]?.isGrouped = true
        }
        groups.append(group)
    }

    /// Notes that the type of `order` is in the group of `type`.
    private mutating func lowerOrder(
        inGroupOf type: borrowing Int,
        to order: borrowing Int,
    ) {
        if let known = reached[type]?.lowestOrderInGroup, order < known {
            reached[type]?.lowestOrderInGroup = copy order
        }
    }
}
