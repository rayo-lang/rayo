import RayoCheckedModule

/// The subject of a statement that names parts of it, such as a `when`: the hidden local that holds it for as long as
/// the names are used, and what the names are to their parts.
struct HeldSubject {
    let local: LocalID
    /// What gives the local its value.
    let value: CheckedExpr
    /// How the statement holds the subject, which decides what its names are: a `let` owns it, and a `ref let` or a
    /// `ref var` refers to where it lies.
    var kind: LocalKind

    var type: RayoType {
        value.type
    }

    var place: CheckedPlace {
        CheckedPlace(root: .local(local, range: value.range))
    }

    var declaration: CheckedStmt {
        .binding(local, at: value.range, value)
    }

    /// What declares a name for a part of the subject: a reference to the part where the subject is lent, and an owner
    /// of it otherwise.
    var partKind: LocalKind {
        kind == .let ? .ownedPart : kind
    }
}
