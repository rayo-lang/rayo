public struct BlockID: Hashable, Sendable {
    public var index: Int

    public init(index: consuming Int) {
        self.index = index
    }
}
