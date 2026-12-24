/// A struct the program declares.
public struct StructType: Equatable, Sendable {
    public var name: String
    /// The fields, in the order the struct declares them.
    public var fields: [Field]

    public init(name: consuming String, fields: consuming [Field]) {
        self.name = name
        self.fields = fields
    }
}
