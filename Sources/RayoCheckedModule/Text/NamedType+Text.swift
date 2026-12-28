extension NamedType {
    /// The lines that declare the type in either dump. An enum's cases follow in declaration order, each after the
    /// number its tag has in the program.
    package var declarationLines: [String] {
        // A type that opts out of copying lists the protocol as the source does.
        let header = name + (optsOutOfCopying ? ": ~Copyable" : "")

        // Write what the type declares, by its kind.
        switch self {
        case .structure(let type):
            let fields = type.fields.map { "  \($0.kind.rawValue) \($0.name): \($0.type)" }
            return ["struct \(header) {"] + fields + ["}"]
        case .enumeration(let type):
            let cases = type.cases.enumerated().map { "  case \($0) \($1.name)\($1.payloadText)" }
            return ["enum \(header) [tag \(type.tag)] {"] + cases + ["}"]
        }
    }
}

private extension EnumCase {
    /// The payload as the source writes it, or nothing where the case has none.
    var payloadText: String {
        // A case with no payload is written by its name alone.
        guard !payload.isEmpty else {
            return ""
        }

        // Write each value's label, where it has one, and its type.
        let values = payload.map { value in
            (value.label.map { "\($0): " } ?? "") + value.type.description
        }
        return "(" + values.joined(separator: ", ") + ")"
    }
}
