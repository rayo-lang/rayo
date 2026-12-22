import RayoIR

/// Blocks gathered into numbered groups, such as the blocks that lead to each block, each group's blocks together in
/// one array. A group's blocks keep the order they were given in, and no group allocates an array of its own.
struct BlockGroups {
    /// Every group's blocks, the first group's first.
    private let blocks: [BlockID]
    /// Where each group's blocks begin in `blocks`, indexed by group, and then where the last group's end.
    private let starts: [Int]

    /// No groups at all.
    init() {
        blocks = []
        starts = [0]
    }

    /// Gathers each of `members` into its group, out of `groupCount` groups numbered from zero.
    init(_ members: borrowing [(group: Int, block: BlockID)], groupCount: borrowing Int) {
        let entries = members.span
        // Count the blocks in each group, then add up the counts before each group to find where its blocks begin.
        var starts = Array(repeating: 0, count: groupCount + 1)
        for index in entries.indices {
            starts[entries[index].group + 1] += 1
        }
        for group in 0..<groupCount {
            starts[group + 1] += starts[group]
        }

        // Place each block at the next free place in its group, which keeps the members' order in the group.
        var blocks = Array(repeating: BlockID(index: 0), count: members.count)
        var next = starts
        for index in entries.indices {
            let member = entries[index]
            blocks[next[member.group]] = member.block
            next[member.group] += 1
        }
        self.blocks = blocks
        self.starts = starts
    }

    /// How many groups there are, empty or not.
    var groupCount: Int { starts.count - 1 }

    /// The blocks of `group`, in the order they were given in.
    subscript(group: Int) -> ArraySlice<BlockID> {
        blocks[starts[group]..<starts[group + 1]]
    }
}
