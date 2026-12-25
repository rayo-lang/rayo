/// A case of an enum. Its place among the enum's cases is its tag.
public struct EnumCase: Equatable, Sendable {
    public let name: String
    /// What a value of the case holds, in the order the case declares it; none where the case has no payload.
    public let payload: [PayloadValue]

    public init(name: consuming String, payload: consuming [PayloadValue] = []) {
        self.name = name
        self.payload = payload
    }
}
