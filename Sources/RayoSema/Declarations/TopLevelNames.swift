import RayoSyntax

/// Which kind of declaration each of a module's top-level names belongs to. A name names one type, or functions: it
/// belongs to the kind that declares it first, and a declaration of the other kind with that name is an error, as a
/// second type is.
struct TopLevelNames {
    /// The kind of declaration a name belongs to.
    enum Kind: Equatable {
        /// A type, of whichever kind declares it.
        case type
        case functions
    }

    private let kinds: [String: Kind]
    /// The names that a type has beside another type or a function, whose uses may mean either.
    let contested: Set<String>

    /// The names of `kept`, the top-level declarations that a module's target keeps, those that failed to parse with a
    /// name among them, and then of `unresolved`, those of each `static if` that failed. Only the declarations that the
    /// target keeps contest a name, since they alone are reported where they do.
    init(of kept: borrowing [Declaration], besides unresolved: borrowing [Declaration] = []) {
        // Note what each declaration that the target keeps makes of its name.
        var kinds: [String: Kind] = [:]
        var contested: Set<String> = []
        for declaration in copy kept {
            // An initializer, a `deinit`, an extension, and a declaration that failed before its name have none.
            guard let name = declaration.name else {
                continue
            }

            // The first of the declarations to declare a name gives it its kind, and functions alone share one.
            let kind: Kind = declaration.declaresType ? .type : .functions
            if let first = kinds[name], first == .type || kind == .type {
                contested.insert(name)
            }
            kinds[name] = kinds[name] ?? kind
        }

        // A declaration that the target may not keep gives a name its kind where no other does.
        for declaration in copy unresolved {
            if let name = declaration.name, kinds[name] == nil {
                kinds[name] = declaration.declaresType ? .type : .functions
            }
        }

        // `_` names nothing, however many declarations write it.
        contested.remove("_")
        self.kinds = kinds
        self.contested = contested
    }

    /// The kind `name` belongs to, nil when no type or function has it.
    func kind(of name: String) -> Kind? {
        kinds[name]
    }
}
