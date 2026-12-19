extension StructType {
    /// Both dumps show enum cases in declaration order so their numbers match the tags used in the program.
    package var declarationLines: [String] {
        guard let cases else {
            let members = fields.map { "  \($0.kind.rawValue) \($0.name): \($0.type)" }
            return ["struct \(name) {"] + members + ["}"]
        }
        let tag = EnumCase.tagType(forCount: cases.count)
        let members = cases.enumerated().map { index, item in
            let parts = zip(item.labels, item.fields).map { label, field in
                (label.map { "\($0): " } ?? "") + fields[field].type.description
            }
            let payload = parts.isEmpty ? "" : "(" + parts.joined(separator: ", ") + ")"
            return "  case \(index) \(item.name)\(payload)"
        }
        return ["enum \(name) [tag \(tag)] {"] + members + ["}"]
    }
}
