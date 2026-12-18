/// A named aggregate. An enum stores its tag first and groups its payload fields by case.
public struct StructType: Equatable, Sendable {
    public var name: String
    public var fields: [Field]

    public let cases: [EnumCase]?

    public init(name: consuming String, fields: consuming [Field], cases: consuming [EnumCase]? = nil) {
        self.cases = consume cases
        self.name = consume name
        self.fields = consume fields
    }
}
