import RayoSyntax

extension TypeExpr {
    /// The name that the type is written around, such as `T` in `*[2 of T]`, or nil where it is written around `()`.
    var innermostName: String? {
        switch self {
        case .named(let name, _):
            name
        case .void:
            nil
        case .array(_, let inner, _),
            .pointer(let inner, _):
            inner.innermostName
        }
    }

    /// The type with `Self` in place of `name` where a pointer leads to it, as in `*T` and `[2 of *T]`.
    func namingSelfInPointees(for name: borrowing String) -> TypeExpr {
        switch self {
        case .named,
            .void:
            self
        case .array(let count, let element, let location):
            .array(count: count, element: element.namingSelfInPointees(for: name), location: location)
        case .pointer(let pointee, let location):
            .pointer(pointee.namingSelf(for: name), location: location)
        }
    }

    /// The type with `Self` in place of `name`.
    private func namingSelf(for name: borrowing String) -> TypeExpr {
        switch self {
        case .named(let written, let location):
            written == copy name ? .named(Keyword.Self.rawValue, location: location) : self
        case .void:
            self
        case .array(let count, let element, let location):
            .array(count: count, element: element.namingSelf(for: name), location: location)
        case .pointer(let pointee, let location):
            .pointer(pointee.namingSelf(for: name), location: location)
        }
    }
}
