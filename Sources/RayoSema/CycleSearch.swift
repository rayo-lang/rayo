/// Finds which nodes of a graph lead back to one another, by a depth-first search that follows each link once. Its time
/// grows with the number of nodes and links. Each node is named by its index.
struct CycleSearch: ~Copyable {
    /// Nodes that each lead to every other one of them, or a node alone.
    struct Group {
        let members: [Int]
        /// Whether a member leads back to itself, as each one of several does.
        let isCycle: Bool
    }

    /// A node on the search's way from the node it started at, each linked to by the one before it.
    private struct Step {
        var node: Int
        /// How many of the node's links the search has followed.
        var followedCount = 0
    }

    /// What the search knows of a node it has reached.
    private struct ReachedNode {
        /// How many nodes the search reached before it.
        var order: Int
        /// The lowest order of a node found so far to be in its group.
        var lowestOrderInGroup: Int
        var isGrouped = false
    }

    /// The nodes that each node links to.
    private let links: [[Int]]

    /// What is known of each node, nil for one not reached yet.
    private var reached: [ReachedNode?]
    private var reachedCount = 0

    private var path: [Step] = []
    /// The nodes reached whose groups aren't complete, in the order they were reached.
    private var ungrouped: [Int] = []
    private var groups: [Group] = []

    private init(links: consuming [[Int]]) {
        reached = Array(repeating: nil, count: links.count)
        self.links = links
    }

    /// The nodes split into groups, where two nodes share a group when each leads to the other. A group comes after
    /// every other group that one of its nodes links to. `links` gives the nodes that each node links to.
    static func groups(of links: borrowing [[Int]]) -> [Group] {
        var search = CycleSearch(links: copy links)
        for node in links.indices where search.reached[node] == nil {
            search.searchNodes(from: node)
        }
        return search.groups
    }

    /// Groups `start` and every node it leads to that isn't grouped yet.
    private mutating func searchNodes(from start: borrowing Int) {
        // The path is an array in place of recursive calls, so a long chain of nodes takes no more of the stack.
        reach(copy start)
        while let step = path.last {
            // Follow the next link of the last node on the path, or leave the node once all are followed.
            if step.followedCount < links[step.node].count {
                path[path.count - 1].followedCount += 1
                follow(links[step.node][step.followedCount], linkedFrom: step.node)
            } else {
                path.removeLast()
                leave(step.node)
            }
        }
    }

    /// Adds `node`, reached for the first time, to the path.
    private mutating func reach(_ node: borrowing Int) {
        reached[node] = ReachedNode(order: reachedCount, lowestOrderInGroup: reachedCount)
        reachedCount += 1
        ungrouped.append(copy node)
        path.append(Step(node: copy node))
    }

    /// Follows the link to `node` from `source`, the last node on the path.
    private mutating func follow(
        _ node: borrowing Int,
        linkedFrom source: borrowing Int,
    ) {
        // A node not reached yet is searched next.
        guard let found = reached[node] else {
            reach(node)
            return
        }

        // Every ungrouped node leads to the last one on the path, so one that it links to is in its group.
        if !found.isGrouped {
            lowerOrder(inGroupOf: source, to: found.order)
        }
    }

    /// Completes the group of `node`, which has just left the path, where `node` is the first of the group reached.
    private mutating func leave(_ node: borrowing Int) {
        // Only a node that was reached can be on the path.
        guard let left = reached[node] else {
            preconditionFailure("a node on the path was reached")
        }

        // A node that shares its group with one reached before it isn't the group's first, so the node before it on the
        // path is in the group too.
        guard left.lowestOrderInGroup == left.order else {
            guard let source = path.last else {
                preconditionFailure("the node a search starts from is the first of its group")
            }
            lowerOrder(inGroupOf: source.node, to: left.lowestOrderInGroup)
            return
        }

        // The group is every ungrouped node reached from `node` on.
        guard let start = ungrouped.lastIndex(of: copy node) else {
            preconditionFailure("a node is ungrouped until its group is complete")
        }
        let members = Array(ungrouped[start...])
        ungrouped.removeSubrange(start...)
        for member in members {
            reached[member]?.isGrouped = true
        }

        // A node alone in its group leads back to itself only by a link of its own.
        let linksToItself = links[node].contains(copy node)
        groups.append(Group(members: members, isCycle: linksToItself || members.count > 1))
    }

    /// Notes that the node of `order` is in the group of `node`.
    private mutating func lowerOrder(
        inGroupOf node: borrowing Int,
        to order: borrowing Int,
    ) {
        if let known = reached[node]?.lowestOrderInGroup, order < known {
            reached[node]?.lowestOrderInGroup = copy order
        }
    }
}
