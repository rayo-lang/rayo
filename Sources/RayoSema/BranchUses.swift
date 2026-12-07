import RayoSyntax

/// What a branch of a `static if` does with the locals in scope around it, found from its syntax alone, so that code
/// no check reaches on this target still counts: the names it may read.
///
/// A name is read wherever it stands but as the local a `=` assigns, or the local the assigned field or element lies
/// in, which the assignment stores to without reading. A name the branch declares names its own local from its
/// declaration to the end of the block that declares it, so its uses there read no local around the branch.
struct BranchUses {
    /// The names of locals around the branch that it may read.
    private(set) var read: Set<String> = []

    init(of branch: Block) {
        add(branch, hiding: [])
    }

    /// Adds what `block` does, where `hidden` holds the names that blocks around it, inside the branch, declare.
    private mutating func add(_ block: Block, hiding hidden: Set<String>) {
        var hidden = hidden
        for statement in block.statements {
            switch statement.kind {
            // A binding's value is read before it declares its name, which a later binding's value may read.
            case .declaration(_, let bindings):
                for binding in bindings {
                    if let value = binding.value { add(value, hiding: hidden) }
                    hidden.insert(binding.name)
                }
            case .error(let boundNames):
                hidden.formUnion(boundNames)
            default:
                add(statement, hiding: hidden)
            }
        }
    }

    /// Adds what `statement`, which declares nothing, does, where `hidden` holds the names the branch declares there.
    private mutating func add(_ statement: Stmt, hiding hidden: Set<String>) {
        switch statement.kind {
        case .assign(let target, .assign, let value):
            addFinding(assigned: target, hiding: hidden)
            add(value, hiding: hidden)

        // A `static if`'s conditions read the target, and never a local.
        case .staticIf(let staticIf):
            for branch in staticIf.branches { add(branch, hiding: hidden) }

        default:
            for child in statement.children { add(child, hiding: hidden) }
        }
    }

    /// Adds what `expr` reads, where `hidden` holds the names the branch declares there.
    private mutating func add(_ expr: Expr, hiding hidden: Set<String>) {
        if case .name(let name) = expr.kind, !hidden.contains(name) { read.insert(name) }
        for child in expr.children { add(child, hiding: hidden) }
    }

    private mutating func add(_ child: SyntaxChild, hiding hidden: Set<String>) {
        switch child {
        case .expression(let expr): add(expr, hiding: hidden)
        case .block(let block): add(block, hiding: hidden)
        }
    }

    /// Adds what finding `place`, the target of a `=`, reads: each index along it, but not the local it starts from.
    private mutating func addFinding(assigned place: Expr, hiding hidden: Set<String>) {
        switch place.kind {
        case .name:
            break
        // A field lies in the local its base starts from. A `pointee` may be the place a pointer points to instead,
        // which reads the pointer to find it.
        case .member(let base, let name, _) where name != "pointee":
            addFinding(assigned: base, hiding: hidden)
        case .element(let base, let index):
            addFinding(assigned: base, hiding: hidden)
            add(index, hiding: hidden)
        // Any other target reads what it names.
        default:
            add(place, hiding: hidden)
        }
    }
}
