import RayoSyntax

extension ParsedFile {
    /// The body of the first declaration in a fixture that starts with a Rayo function.
    var firstFunctionBody: Block? {
        guard case .function(let function)? = declarations.first?.kind,
              case .body(let body) = function.implementation else {
            return nil
        }
        return body
    }

    /// The file's declarations outside any `static if`, in source order.
    var declarations: [Declaration] {
        items.compactMap { item in
            guard case .declaration(let declaration) = item else { return nil }
            return declaration
        }
    }
}
