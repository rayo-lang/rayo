import RayoCheckedModule

/// A local or a parameter, or the part of one that a path of fields leads to.
struct LocalPart: Hashable {
    let local: LocalID
    /// The names of the fields that lead from the local to the part, the outermost first. Empty for the whole local.
    var fields: [String] = []

    /// Whether the part holds all of `other`.
    func contains(_ other: borrowing LocalPart) -> Bool {
        local == other.local && other.fields.starts(with: fields)
    }
}
