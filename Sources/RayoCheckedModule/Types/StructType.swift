/// A struct the program declares.
public struct StructType: Equatable, Sendable {
    public var name: String
    /// The fields, in the order the struct declares them.
    public let fields: [Field]
    /// The index of the first field of each name, in a struct of many fields; empty in a struct of few.
    private let indicesByName: [String: Int]

    /// The most fields that a struct finds by looking at each, which costs less than a dictionary up to this many.
    private static var fewFieldLimit: Int { 8 }

    public init(name: consuming String, fields: consuming [Field]) {
        // Index the names of many fields, so that a body that names each of them doesn't look at all of them each time.
        let isFew = fields.count <= Self.fewFieldLimit
        indicesByName = isFew ? [:] : Self.indicesByName(of: fields)

        // Keep what the struct declares.
        self.name = name
        self.fields = fields
    }

    /// The index of the first of `fields` with each name.
    private static func indicesByName(of fields: borrowing [Field]) -> [String: Int] {
        let named = (copy fields).enumerated().map { ($0.element.name, $0.offset) }
        return Dictionary(named) { first, _ in first }
    }

    /// The index in `fields` of the field called `name`, or nil where the struct has none.
    public func fieldIndex(named name: borrowing String) -> Int? {
        guard fields.count <= Self.fewFieldLimit else {
            return indicesByName[copy name]
        }
        return fields.firstIndex { [name = copy name] in $0.name == name }
    }
}
