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

    /// A pattern numbers its bindings within one case. The layout table numbers fields across all cases.
    public func payloadField(of variant: borrowing EnumCaseID, at position: borrowing Int) -> Int {
        guard let cases else {
            preconditionFailure("only an enum has a payload")
        }
        let item = cases[variant.index]
        guard item.name == variant.name, item.labels.indices.contains(position) else {
            preconditionFailure("the payload must belong to the matched case")
        }
        return item.fields.lowerBound + position
    }
}
