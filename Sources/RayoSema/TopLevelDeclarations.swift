import RayoSyntax

/// The declarations a file keeps for its target: those outside every `static if`, and those of each branch the target
/// takes, in source order. It also holds the declarations of each `static if` whose condition failed, which keeps
/// neither branch, so that their names can be declared as failed, and their uses report nothing more.
struct TopLevelDeclarations {
    /// The declarations the target keeps, in source order.
    private(set) var kept: [Declaration] = []
    /// The declarations in either branch of a `static if` whose condition failed, at any depth.
    private(set) var unresolved: [Declaration] = []

    /// The declarations among `items` that `target` keeps. Reports each condition that the target tests and that
    /// fails; a condition in a branch the target doesn't take is never tested.
    init(of items: [FileItem], for target: Target, reporting errors: ErrorList) {
        keep(items, for: target, reporting: errors)
    }

    /// Keeps the declarations among `items` that `target` keeps.
    private mutating func keep(_ items: [FileItem], for target: Target, reporting errors: ErrorList) {
        for item in items {
            switch item {
            case .declaration(let declaration):
                kept.append(declaration)

            // A `static if` keeps the branch the target takes, and one whose condition fails keeps neither.
            case .staticIf(let staticIf):
                guard let holds = target.meets(staticIf.condition, reporting: errors) else {
                    unresolved += Self.declarations(in: staticIf.then + (staticIf.otherwise ?? []))
                    continue
                }
                keep((holds ? staticIf.then : staticIf.otherwise) ?? [], for: target, reporting: errors)
            }
        }
    }

    /// Every declaration among `items`, those in each branch of each `static if` among them included.
    private static func declarations(in items: [FileItem]) -> [Declaration] {
        items.flatMap { item in
            switch item {
            case .declaration(let declaration): [declaration]
            case .staticIf(let staticIf): declarations(in: staticIf.then + (staticIf.otherwise ?? []))
            }
        }
    }
}
