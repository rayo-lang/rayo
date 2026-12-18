import RayoSyntax

/// The declarations a module keeps for its target: those outside every `static if`, and those of each branch the target
/// takes, in source order. It also holds the declarations of each `static if` with a condition that failed, which keeps
/// no branch, so that their names can be declared as failed, and their uses report nothing more.
struct TopLevelDeclarations {
    /// The declarations the target keeps, in source order.
    private(set) var kept: [Declaration] = []
    /// The declarations in each branch of a `static if` with a condition that failed, at any depth.
    private(set) var unresolved: [Declaration] = []

    /// The declarations among `items` that `target` keeps. Reports each condition that the target tests and that
    /// fails, each of an `else static if` chain included; a condition in a branch the target doesn't take is never
    /// tested.
    init(of items: [FileItem], for target: Target, reporting errors: ErrorList) {
        keep(items, for: target, reporting: errors)
    }

    /// Keeps the declarations among `items` that `target` keeps.
    private mutating func keep(_ items: [FileItem], for target: Target, reporting errors: ErrorList) {
        for item in items {
            switch item {
            case .declaration(let declaration):
                kept.append(declaration)

            // A `static if` keeps the branch the target takes, and one with a condition that fails keeps none.
            case .staticIf(let staticIf):
                guard let branches = target.branches(of: staticIf, reporting: errors) else {
                    unresolved += Self.declarations(in: staticIf)
                    continue
                }
                keep(branches.taken ?? [], for: target, reporting: errors)
            }
        }
    }

    /// Every declaration in each branch of `staticIf`, at any depth.
    private static func declarations(in staticIf: StaticIf<[FileItem]>) -> [Declaration] {
        staticIf.branches.joined().flatMap { item in
            switch item {
            case .declaration(let declaration): [declaration]
            case .staticIf(let nested): declarations(in: nested)
            }
        }
    }
}
