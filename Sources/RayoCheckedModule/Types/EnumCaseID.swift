/// Identifies a case within the enum at a place. Its declaration order determines its tag.
public struct EnumCaseID: Hashable, Comparable, Sendable {
    public let index: Int
    public let name: String

    public init(index: consuming Int, name: consuming String) {
        self.index = consume index
        self.name = consume name
    }

    public static func < (lhs: borrowing Self, rhs: borrowing Self) -> Bool {
        lhs.index == rhs.index ? lhs.name < rhs.name : lhs.index < rhs.index
    }
}
