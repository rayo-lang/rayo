/// One of the values that an enum's case holds.
public struct PayloadValue: Equatable, Sendable {
    /// The label the case declares the value with, or nil where it has none.
    public let label: String?
    public let type: RayoType

    public init(label: consuming String? = nil, type: consuming RayoType) {
        self.label = label
        self.type = type
    }
}
