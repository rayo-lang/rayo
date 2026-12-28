import RayoCheckedModule

/// The subject of a statement that names parts of it, such as a `when`: the hidden local that holds it for as long as
/// the names are used, and how the names take their parts.
struct HeldSubject {
    let local: LocalID
    /// What gives the local its value.
    let value: CheckedExpr
    /// How the statement takes each part of the subject, whether or not it names the part.
    var partUse: PartUse
    /// What the statement lends with `&`, or nil for any other subject.
    var shared: SharedSubject?
    /// What keeps the subject whole though the statement owns it, or nil where its parts may move out.
    var keeper: SubjectKeeper?

    var type: RayoType {
        value.type
    }

    /// What declares a name for a part of the subject: a `ref let` or a `ref var` of the part where the statement
    /// lends it the subject, and an owner of the part otherwise.
    var partKind: LocalKind {
        switch partUse {
        case .move:
            .ownedPart
        case .borrow:
            .refLet
        case .lendForChange:
            .refVar
        }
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

/// What keeps the value that a statement owns whole for as long as the names of its parts are used, so that the names
/// only refer to their parts.
enum SubjectKeeper {
    /// The `deinit` of the type, which needs the whole value.
    case deinitOf(StructID)
    /// An array that the subject lies in an element of. `temporary`, as the source writes it, is the array or holds it.
    case array(temporary: String)
}
