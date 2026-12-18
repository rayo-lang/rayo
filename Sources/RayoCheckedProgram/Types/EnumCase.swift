/// A case's position gives its tag. Its payload occupies a range of the aggregate's logical fields.
public struct EnumCase: Equatable, Sendable {
    public let name: String
    public let labels: [String?]
    public let fields: Range<Int>

    public init(name: consuming String, labels: consuming [String?], startingAt start: borrowing Int) {
        fields = start..<(start + labels.count)
        self.name = consume name
        self.labels = consume labels
    }

    public static func tagType(forCount count: borrowing Int) -> ScalarType {
        switch count {
        case ...256: .uint8
        case ...65536: .uint16
        case ...4294967296: .uint32
        default: .uint64
        }
    }
}
