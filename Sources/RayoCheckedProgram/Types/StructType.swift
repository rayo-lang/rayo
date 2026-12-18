/// A named aggregate. An enum stores its tag first and groups its payload fields by case.
public struct StructType: Equatable, Sendable {
    public var name: String
    public var fields: [Field]

    public let cases: [EnumCase]?

    public init(name: String, fields: [Field], cases: [EnumCase]? = nil) {
        self.cases = cases
        self.name = name
        self.fields = fields
    }
}
