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
    /// What the statement lends with `&`, or nil for any other subject.
    var shared: SharedSubject?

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

/// What a statement lends with `&` to the names of its parts, none of which can change through them.
struct SharedSubject {
    /// The lent place or temporary, as the source writes it after the `&`.
    let text: String
    /// Whether `mutable` could lend it in place of the `&`, so that its parts could change.
    let canLendForChange: Bool
}
