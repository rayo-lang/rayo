/// The block selected by one integer value in a switch.
public struct SwitchTarget: Equatable, Sendable {
    public let value: Int128
    public var block: BlockID

    public init(value: consuming Int128, block: consuming BlockID) {
        self.value = consume value
        self.block = consume block
    }
}
