import RayoSyntax

extension SourceFile {
    /// The file's declarations outside any `static if`, in source order.
    var declarations: [Declaration] {
        items.compactMap { item in
            guard case .declaration(let declaration) = item else { return nil }
            return declaration
        }
    }
}
