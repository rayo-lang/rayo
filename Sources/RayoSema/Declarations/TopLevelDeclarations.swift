import RayoSyntax

/// The declarations a module keeps for its target: those outside every `static if`, and those of each branch the target
/// takes, in source order. It also holds the declarations of each `static if` that failed to parse, or whose condition
/// failed, which keeps no branch, so that their names can be declared as failed, and their uses report nothing more.
struct TopLevelDeclarations {
    /// The declarations the target keeps, in source order.
    private(set) var kept: [Declaration] = []
    /// The declarations in each branch of a `static if` that failed to parse, or whose condition failed, at any depth.
    private(set) var unresolved: [Declaration] = []
    /// Whether a `static if` the target may keep failed to parse, so it may hold declarations the parser didn't read.
    private(set) var mayLackDeclarations = false

    /// Whether an error may hide a `main`, the program's entry point.
    var mayHideMain: Bool {
        // A `main` that the parser skipped, as it skips one after a missing `{`, can't be found.
        if mayLackDeclarations {
            return true
        }

        // Otherwise, look for a `main` among the declarations that failed, or whose `static if` did.
        let failedToParse = kept.contains { declaration in
            guard case .failed = declaration.kind else {
                return false
            }
            return Self.mayDeclareMain(declaration)
        }
        return failedToParse || unresolved.contains(where: Self.mayDeclareMain)
    }

    /// The declarations among `items` that `target` keeps. Reports each condition that the target tests and that
    /// fails, each of an `else static if` chain included; a condition in a branch the target doesn't take is never
    /// tested.
    init(of items: borrowing [FileItem], for target: borrowing Target, reporting errors: borrowing ErrorList) {
        keep(items, for: target, reporting: errors)
    }

    /// Keeps the declarations among `items` that `target` keeps.
    private mutating func keep(
        _ items: borrowing [FileItem],
        for target: borrowing Target,
        reporting errors: borrowing ErrorList,
    ) {
        for item in copy items {
            switch item {
            case .declaration(let declaration):
                kept.append(declaration)

            // A `static if` keeps the branch the target takes, and one with a condition that fails keeps none.
            case .staticIf(let staticIf):
                do {
                    keep(try target.takenBranch(of: staticIf) ?? [], for: target, reporting: errors)
                } catch {
                    error.report(to: errors)
                    leaveUnresolved([item])
                }

            // One that failed to parse doesn't say which branch the target takes.
            case .failedStaticIf:
                leaveUnresolved([item])
            }
        }
    }

    /// Adds every declaration among `items`, those in each branch of a `static if` included, to the unresolved ones.
    private mutating func leaveUnresolved(_ items: borrowing [FileItem]) {
        for item in copy items {
            switch item {
            case .declaration(let declaration):
                unresolved.append(declaration)
            case .staticIf(let staticIf):
                for branch in staticIf.branches {
                    leaveUnresolved(branch)
                }
            case .failedStaticIf(let itemsRead):
                leaveUnresolved(itemsRead)
                mayLackDeclarations = true
            }
        }
    }

    /// Whether `declaration` declares a `main`, or might have if it hadn't failed to parse. Only a Rayo function can
    /// provide the executable's entry point.
    private static func mayDeclareMain(_ declaration: borrowing Declaration) -> Bool {
        switch declaration.kind {
        case .function(let function):
            guard case .body = function.implementation else {
                return false
            }
            return function.name == "main"
        case .failed(let failed):
            return failed.kind == .function && (failed.name == nil || failed.name == "main")
        case .initializer,
            .deinitializer,
            .structure,
            .enumeration,
            .extension,
            .failedExtension:
            return false
        }
    }
}
