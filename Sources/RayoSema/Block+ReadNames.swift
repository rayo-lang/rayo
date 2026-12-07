import RayoSyntax

extension Block {
    /// The names the block's code may read, found from its syntax alone, so that code no target here checks still
    /// counts. A name is read wherever it stands but as the local a `=` assigns, or the local the assigned field or
    /// element lies in, which the assignment stores to without reading.
    var readNames: Set<String> {
        var names: Set<String> = []
        for statement in statements { statement.addReadNames(to: &names) }
        return names
    }
}

private extension Stmt {
    /// Adds the names the statement may read to `names`.
    func addReadNames(to names: inout Set<String>) {
        switch kind {
        case .assign(let target, .assign, let value):
            target.addNamesFindingAssignedPlace(to: &names)
            value.addReadNames(to: &names)

        // A `static if`'s conditions read the target, and never a local.
        case .staticIf(let staticIf):
            for branch in staticIf.branches { names.formUnion(branch.readNames) }

        default:
            for child in children { child.addReadNames(to: &names) }
        }
    }
}

private extension Expr {
    /// Adds the names the expression may read to `names`.
    func addReadNames(to names: inout Set<String>) {
        if case .name(let name) = kind { names.insert(name) }
        for child in children { child.addReadNames(to: &names) }
    }

    /// Adds to `names` the names that finding the place the expression names, as the target of a `=`, may read: each
    /// index along it, but not the local it starts from.
    func addNamesFindingAssignedPlace(to names: inout Set<String>) {
        switch kind {
        case .name:
            break
        // A field lies in the local its base starts from. A `pointee` may be the place a pointer points to instead,
        // which reads the pointer to find it.
        case .member(let base, let name, _) where name != "pointee":
            base.addNamesFindingAssignedPlace(to: &names)
        case .element(let base, let index):
            base.addNamesFindingAssignedPlace(to: &names)
            index.addReadNames(to: &names)
        // Any other target reads what it names.
        default:
            addReadNames(to: &names)
        }
    }
}

private extension SyntaxChild {
    /// Adds the names the child may read to `names`.
    func addReadNames(to names: inout Set<String>) {
        switch self {
        case .expression(let expr): expr.addReadNames(to: &names)
        case .block(let block): names.formUnion(block.readNames)
        }
    }
}
