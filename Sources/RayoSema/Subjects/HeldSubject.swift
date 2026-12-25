import RayoCheckedModule

/// The subject of a statement that names parts of it, such as a `when`: the hidden local that holds it for as long as
/// the names are used, and what the names are to their parts.
struct HeldSubject {
    let local: LocalID
    /// What gives the local its value.
    let value: CheckedExpr
    /// What declares a name for a part of the subject: a `ref let` or a `ref var` of the part where the statement
    /// lends it the subject, and an owner of the part otherwise.
    var partKind: LocalKind
    /// The place that the statement lends with `&`, as the source writes it, where `mutable` could lend it too. Nil
    /// for any other subject.
    var changeablePlace: String?

    var type: RayoType {
        value.type
    }

    var place: CheckedPlace {
        CheckedPlace(root: .local(local, range: value.range))
    }

    var declaration: CheckedStmt {
        .binding(local, at: value.range, value)
    }
}
