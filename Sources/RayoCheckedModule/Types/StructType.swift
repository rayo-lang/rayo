/// A struct the program declares.
public struct StructType: Equatable, Sendable {
    public var name: String
    /// The fields, in the order the struct declares them. No two share a name, since a struct that repeats one makes no
    /// type.
    public let fields: [Field]
    /// Whether the struct lists `~Copyable`, so its values are never copied, whatever its fields.
    public let optsOutOfCopying: Bool
    /// Whether the struct declares a `deinit`, so its values are never copied, and destroying one runs code.
    public let declaresDeinit: Bool
    /// The index of each field by its name, in a struct of many fields; empty in a struct of few.
    private let indicesByName: [String: Int]

    /// The most fields that a struct finds by looking at each, which costs less than a dictionary up to this many.
    private static var fewFieldLimit: Int { 8 }

    public init(
        name: consuming String,
        fields: consuming [Field],
        optsOutOfCopying: consuming Bool = false,
        declaresDeinit: consuming Bool = false,
    ) {
        // Index the names of many fields, so that a body that names each of them doesn't look at all of them each time.
        let isFew = fields.count <= Self.fewFieldLimit
        indicesByName = isFew ? [:] : Self.indicesByName(of: fields)

        // Keep what the struct declares.
        self.name = name
        self.fields = fields
        self.optsOutOfCopying = optsOutOfCopying
        self.declaresDeinit = declaresDeinit
    }

    /// The index of each of `fields` by its name.
    private static func indicesByName(of fields: borrowing [Field]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: (copy fields).enumerated().map { ($0.element.name, $0.offset) })
    }

    /// The index in `fields` of the field called `name`, or nil where the struct has none.
    public func fieldIndex(named name: borrowing String) -> Int? {
        guard fields.count <= Self.fewFieldLimit else {
            return indicesByName[copy name]
        }
        return fields.firstIndex { [name = copy name] in $0.name == name }
    }

    /// The index in `fields` of the field that an argument with `label` gives its value, or nil where the struct has
    /// none.
    public func fieldIndex(labeled label: borrowing String) -> Int? {
        // A field named by a keyword has the word in backticks, which its label lacks.
        fieldIndex(named: label) ?? fieldIndex(named: "`\(label)`")
    }
}
