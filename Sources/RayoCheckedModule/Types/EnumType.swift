/// An enum the program declares. A value of it is one of its cases, which its tag tells, and holds that case's payload.
public struct EnumType: Equatable, Sendable {
    public let name: String
    /// The type of the tag, which holds the index of the value's case.
    public let tag: ScalarType
    /// The cases, in the order the enum declares them.
    public let cases: [EnumCase]
    /// Whether any of the cases holds a payload. It is kept, since enums may have thousands of cases to look through.
    public let hasPayload: Bool
    /// Whether the enum lists `~Copyable`, so its values are never copied, whatever its payloads.
    public let optsOutOfCopying: Bool
    /// Whether the enum declares a `deinit`, which runs as a value of it is destroyed, whichever case it holds.
    public let declaresDeinit: Bool

    public init(
        name: consuming String,
        cases: consuming [EnumCase],
        optsOutOfCopying: consuming Bool = false,
        declaresDeinit: consuming Bool = false,
    ) {
        tag = Self.tagType(forCount: cases.count)
        hasPayload = cases.contains { !$0.payload.isEmpty }
        self.name = name
        self.cases = cases
        self.optsOutOfCopying = optsOutOfCopying
        self.declaresDeinit = declaresDeinit
    }

    /// The narrowest type that holds the index of each of `count` cases.
    static func tagType(forCount count: borrowing Int) -> ScalarType {
        switch count {
        case ...256:
            .uint8
        case ...65536:
            .uint16
        case ...4294967296:
            .uint32
        default:
            .uint64
        }
    }
}
