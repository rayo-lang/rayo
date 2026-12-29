import RayoCheckedModule

/// A local or a parameter, or the part of one that a path of fields leads to.
struct LocalPart {
    let local: LocalID
    /// The names of the fields that lead from the local to the part, the outermost first. Empty for the whole local.
    var fields: [String] = []
}
